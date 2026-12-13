import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../utils/format.dart';
import '../widgets/media_viewer.dart';
import '../widgets/permission_needed.dart';
import 'review_screen.dart';

enum SwipeKind { keep, trash, skip }

class _HistoryEntry {
  final SwipeKind kind;
  final AssetEntity asset;
  const _HistoryEntry(this.kind, this.asset);
}

const _keepColor = Color(0xFF69F0AE);
const _trashColor = Color(0xFFFF5252);
const _skipColor = Color(0xFFFFD740);

class SwipeScreen extends StatefulWidget {
  const SwipeScreen({super.key});

  @override
  State<SwipeScreen> createState() => _SwipeScreenState();
}

class _SwipeScreenState extends State<SwipeScreen> with SingleTickerProviderStateMixin {
  final store = ProgressStore.instance;
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220));

  /// Photos of this batch still to decide, in order.
  List<AssetEntity> _session = [];
  int _index = 0;

  /// How many of the batch were already done before this visit.
  int _doneBefore = 0;
  int _batchTotal = 0;

  bool _loading = true;
  bool _denied = false;
  bool _busy = false;
  String _loadingText = 'Loading your gallery…';
  final List<_HistoryEntry> _history = [];
  final Map<String, Future<Uint8List?>> _images = {};
  final Map<String, Future<int>> _sizes = {};
  Offset _drag = Offset.zero;
  Animation<Offset>? _flyAnim;

  bool get _done => _index >= _session.length;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  Future<void> _load({bool forceNew = false}) async {
    final ok = await MediaService.requestAccess();
    if (!ok) {
      setState(() {
        _loading = false;
        _denied = true;
      });
      return;
    }
    final all = await MediaService.loadAll(onProgress: (n, t) {
      if (mounted) setState(() => _loadingText = 'Loading your gallery… $n / $t');
    });

    // Resume the saved batch if it still has photos left.
    var remaining = <AssetEntity>[];
    if (!forceNew && store.batch.isNotEmpty) {
      final byId = {for (final a in all) a.id: a};
      remaining = [
        for (final id in store.batch)
          if (!store.isDone(id) && byId[id] != null) byId[id]!,
      ];
    }
    if (remaining.isEmpty) {
      // Photos skipped in the last batch wait one batch before coming back.
      final skippedLast = Set.of(store.batchSkipped);
      remaining = all
          .where((a) =>
              !store.reviewed.contains(a.id) &&
              !store.pending.containsKey(a.id) &&
              !skippedLast.contains(a.id))
          .take(store.goal)
          .toList();
      if (remaining.isEmpty && skippedLast.isNotEmpty) {
        remaining = all.where((a) => skippedLast.contains(a.id)).take(store.goal).toList();
      }
      store.startBatch(remaining.map((a) => a.id).toList());
    }
    if (!mounted) return;
    setState(() {
      _session = remaining;
      _batchTotal = store.batch.length;
      _doneBefore = _batchTotal - remaining.length;
      _index = 0;
      _history.clear();
      _loading = false;
    });
  }

  Future<Uint8List?> _imageFor(AssetEntity a) => _images.putIfAbsent(
        a.id,
        () => a.thumbnailDataWithSize(const ThumbnailSize(1080, 1920), quality: 85),
      );

  Future<int> _sizeFor(AssetEntity a) => _sizes.putIfAbsent(a.id, () => MediaService.fileSize(a));

  /// Loads the next few pictures ahead of time and forgets old ones.
  void _prefetch() {
    final from = max(0, _index - 2);
    final to = min(_index + 3, _session.length);
    for (var i = _index; i < to; i++) {
      _imageFor(_session[i]);
      _sizeFor(_session[i]);
    }
    final keep = {for (var i = from; i < to; i++) _session[i].id};
    _images.removeWhere((id, _) => !keep.contains(id));
  }

  Future<void> _decide(SwipeKind kind) async {
    if (_done || _busy) return;
    _busy = true;
    HapticFeedback.selectionClick();
    final size = MediaQuery.sizeOf(context);
    final target = switch (kind) {
      SwipeKind.keep => Offset(size.width * 1.4, _drag.dy),
      SwipeKind.trash => Offset(-size.width * 1.4, _drag.dy),
      SwipeKind.skip => Offset(_drag.dx, -size.height),
    };
    final asset = _session[_index];
    await _animateTo(target);
    switch (kind) {
      case SwipeKind.trash:
        final bytes = await _sizeFor(asset);
        store.queueTrash(PendingItem(id: asset.id, isVideo: asset.type == AssetType.video, size: bytes));
      case SwipeKind.keep:
        store.markKept(asset.id);
      case SwipeKind.skip:
        store.skip(asset.id);
    }
    if (!mounted) return;
    setState(() {
      _history.add(_HistoryEntry(kind, asset));
      _index++;
      _drag = Offset.zero;
      _flyAnim = null;
    });
    _busy = false;
  }

  Future<void> _animateTo(Offset target) async {
    _flyAnim = Tween<Offset>(begin: _drag, end: target)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    await _anim.forward(from: 0);
  }

  Future<void> _snapBack() async {
    _busy = true;
    await _animateTo(Offset.zero);
    if (!mounted) return;
    setState(() {
      _drag = Offset.zero;
      _flyAnim = null;
    });
    _busy = false;
  }

  void _undo() {
    if (_history.isEmpty || _busy) return;
    HapticFeedback.lightImpact();
    final last = _history.removeLast();
    switch (last.kind) {
      case SwipeKind.keep:
        store.undoKept(last.asset.id);
      case SwipeKind.trash:
        store.undoTrash(last.asset.id);
      case SwipeKind.skip:
        store.undoSkip(last.asset.id);
    }
    setState(() => _index--);
  }

  void _onPanEnd(DragEndDetails d) {
    if (_busy) return;
    final w = MediaQuery.sizeOf(context).width;
    final v = d.velocity.pixelsPerSecond;
    final horizontalFling = v.dx.abs() > 900 && v.dx.abs() > v.dy.abs();
    final upFling = v.dy < -1200 && v.dy.abs() > v.dx.abs();
    if (_drag.dx > w * 0.28 || (horizontalFling && v.dx > 0)) {
      _decide(SwipeKind.keep);
    } else if (_drag.dx < -w * 0.28 || (horizontalFling && v.dx < 0)) {
      _decide(SwipeKind.trash);
    } else if ((_drag.dy < -160 && _drag.dx.abs() < 80) || upFling) {
      _decide(SwipeKind.skip);
    } else {
      _snapBack();
    }
  }

  Future<void> _openReview() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ReviewScreen()));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(_loadingText, style: const TextStyle(color: Colors.white70)),
          ]),
        ),
      );
    }
    if (_denied) return const PermissionNeeded();

    _prefetch();
    final position = min(_doneBefore + _index + 1, _batchTotal);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(children: [
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 12, 0),
                child: Row(children: [
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        _done ? 'Batch finished' : '$position of $_batchTotal',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _batchTotal == 0 ? 1 : (_doneBefore + _index) / _batchTotal,
                          minHeight: 4,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 12),
                  if (store.pending.isNotEmpty) _ReviewPill(count: store.pending.length, onTap: _openReview),
                ]),
              ),
              Expanded(child: _done ? _buildFinished() : _buildDeck()),
              if (!_done) _buildControls(),
            ]),
            if (!store.coachSeen && !_done) _CoachOverlay(onDone: store.setCoachSeen),
          ]),
        ),
      ),
    );
  }

  Widget _buildDeck() {
    final current = _session[_index];
    final next = _index + 1 < _session.length ? _session[_index + 1] : null;
    final width = MediaQuery.sizeOf(context).width;

    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        final offset = _flyAnim?.value ?? _drag;
        final threshold = width * 0.28;
        final keepP = (offset.dx / threshold).clamp(0.0, 1.0);
        final trashP = (-offset.dx / threshold).clamp(0.0, 1.0);
        final upP = offset.dx.abs() < 60 ? (-offset.dy / 160).clamp(0.0, 1.0) : 0.0;
        final pull = max(max(keepP, trashP), upP);
        return Stack(children: [
          if (next != null)
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Transform.scale(
                  scale: 0.94 + 0.06 * pull,
                  child: _MediaCard(
                    key: ValueKey('next_${next.id}'),
                    asset: next,
                    image: _imageFor(next),
                    size: _sizeFor(next),
                    dimmed: true,
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: GestureDetector(
              onPanUpdate: (d) {
                if (_busy) return;
                setState(() => _drag += d.delta);
              },
              onPanEnd: _onPanEnd,
              onTap: () => MediaViewer.open(context, current),
              child: Transform.translate(
                offset: offset,
                child: Transform.rotate(
                  angle: offset.dx / 1200,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Stack(fit: StackFit.expand, children: [
                      _MediaCard(
                        key: ValueKey(current.id),
                        asset: current,
                        image: _imageFor(current),
                        size: _sizeFor(current),
                      ),
                      // Colour wash shows which way the card will go.
                      IgnorePointer(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: ColoredBox(
                            color: (upP > max(keepP, trashP)
                                    ? _skipColor
                                    : (offset.dx >= 0 ? Colors.green : Colors.red))
                                .withValues(alpha: 0.28 * pull),
                          ),
                        ),
                      ),
                      if (keepP > 0)
                        Positioned(
                          top: 56,
                          left: 24,
                          child: Opacity(opacity: keepP, child: const _Stamp('KEEP', _keepColor, -0.22, Icons.favorite)),
                        ),
                      if (trashP > 0)
                        Positioned(
                          top: 56,
                          right: 24,
                          child: Opacity(opacity: trashP, child: const _Stamp('TRASH', _trashColor, 0.22, Icons.delete)),
                        ),
                      if (upP > 0)
                        Positioned(
                          bottom: 110,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: Opacity(opacity: upP, child: const _Stamp('SKIP', _skipColor, 0, Icons.skip_next)),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ]);
      },
    );
  }

  Widget _buildControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _ActionButton(
          icon: Icons.delete_outline,
          label: 'Trash',
          color: _trashColor,
          big: true,
          onTap: () => _decide(SwipeKind.trash),
        ),
        _ActionButton(icon: Icons.undo, label: 'Undo', color: Colors.white70, onTap: _history.isEmpty ? null : _undo),
        _ActionButton(icon: Icons.skip_next_outlined, label: 'Skip', color: _skipColor, onTap: () => _decide(SwipeKind.skip)),
        _ActionButton(
          icon: Icons.favorite_border,
          label: 'Keep',
          color: _keepColor,
          big: true,
          onTap: () => _decide(SwipeKind.keep),
        ),
      ]),
    );
  }

  Widget _buildFinished() {
    final kept = _history.where((h) => h.kind == SwipeKind.keep).length;
    final trashed = _history.where((h) => h.kind == SwipeKind.trash).length;
    final skipped = _history.where((h) => h.kind == SwipeKind.skip).length;
    final allDone = _session.isEmpty;
    final t = Theme.of(context).textTheme;
    Widget stat(String value, String label, Color color) => Expanded(
          child: Column(children: [
            Text(value, style: t.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
            Text(label, style: const TextStyle(color: Colors.white70)),
          ]),
        );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(allDone ? Icons.check_circle_outline : Icons.celebration, size: 72, color: Colors.amberAccent),
          const SizedBox(height: 16),
          Text(
            allDone ? 'All caught up' : 'Batch done!',
            style: t.headlineSmall?.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          if (allDone)
            const Text(
              'Every photo in your gallery has been reviewed.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
            )
          else
            Row(children: [
              stat('$kept', 'kept', _keepColor),
              stat('$trashed', 'to trash', _trashColor),
              stat('$skipped', 'skipped', _skipColor),
            ]),
          const SizedBox(height: 28),
          if (store.pending.isNotEmpty) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _openReview,
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text('Review ${store.pending.length} for Trash · ${formatBytes(store.pendingBytes)}'),
            ),
            const SizedBox(height: 12),
          ],
          if (!allDone)
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(48),
                side: const BorderSide(color: Colors.white38),
              ),
              onPressed: () {
                setState(() {
                  _loading = true;
                  _images.clear();
                  _sizes.clear();
                });
                _load(forceNew: true);
              },
              child: Text('Next ${store.goal} photos'),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back home')),
        ]),
      ),
    );
  }
}

class _ReviewPill extends StatelessWidget {
  final int count;
  final VoidCallback onTap;
  const _ReviewPill({required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x33FF5252),
      shape: const StadiumBorder(side: BorderSide(color: Color(0x88FF5252))),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.delete_sweep_outlined, color: Color(0xFFFF8A80), size: 18),
            const SizedBox(width: 6),
            Text(
              '$count to trash',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ]),
        ),
      ),
    );
  }
}

class _MediaCard extends StatelessWidget {
  final AssetEntity asset;
  final Future<Uint8List?> image;
  final Future<int> size;
  final bool dimmed;

  const _MediaCard({
    super.key,
    required this.asset,
    required this.image,
    required this.size,
    this.dimmed = false,
  });

  @override
  Widget build(BuildContext context) {
    final isVideo = asset.type == AssetType.video;
    final received = isReceived(asset);
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: ColoredBox(
        color: const Color(0xFF151515),
        child: Stack(fit: StackFit.expand, children: [
          FutureBuilder<Uint8List?>(
            future: image,
            builder: (context, snap) {
              if (snap.data != null) {
                return Image.memory(snap.data!, fit: BoxFit.contain, gaplessPlayback: true);
              }
              if (snap.connectionState == ConnectionState.done) {
                return const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white38, size: 64));
              }
              return const Center(child: CircularProgressIndicator());
            },
          ),
          if (isVideo)
            const Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 52),
                ),
              ),
            ),
          if (dimmed) const ColoredBox(color: Colors.black54),
          if (!dimmed) ...[
            Positioned(
              top: 12,
              left: 12,
              child: Row(children: [
                _Badge(
                  icon: received ? Icons.call_received : Icons.photo_camera_outlined,
                  text: sourceLabel(asset),
                ),
                if (isVideo) ...[
                  const SizedBox(width: 6),
                  _Badge(icon: Icons.videocam_outlined, text: formatDuration(asset.duration)),
                ],
              ]),
            ),
            Positioned(
              top: 12,
              right: 12,
              child: _Badge(
                icon: isVideo ? Icons.play_circle_outline : Icons.zoom_out_map,
                text: isVideo ? 'Tap to play' : 'Tap to zoom',
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xDD000000), Colors.transparent],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 40, 18, 16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(
                      formatLongDate(asset.createDateTime),
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 20),
                    ),
                    const SizedBox(height: 2),
                    FutureBuilder<int>(
                      future: size,
                      builder: (context, s) => Text(
                        [
                          formatWeekdayTime(asset.createDateTime),
                          if (s.hasData && s.data! > 0) formatBytes(s.data!),
                        ].join('  ·  '),
                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Badge({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500)),
        ]),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  final String text;
  final Color color;
  final double angle;
  final IconData icon;
  const _Stamp(this.text, this.color, this.angle, this.icon);

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 4),
          borderRadius: BorderRadius.circular(12),
          color: Colors.black38,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(width: 8),
          Text(text, style: TextStyle(color: color, fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: 2)),
        ]),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool big;
  final VoidCallback? onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    this.big = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final size = big ? 64.0 : 50.0;
    final enabled = onTap != null;
    final c = enabled ? color : Colors.white24;
    return Tooltip(
      message: label,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: big ? c.withValues(alpha: 0.16) : Colors.white10,
          shape: CircleBorder(
            side: BorderSide(color: big ? c.withValues(alpha: 0.6) : Colors.transparent, width: 1.5),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: size, height: size, child: Icon(icon, color: c, size: size * 0.46)),
          ),
        ),
        const SizedBox(height: 6),
        Text(label, style: TextStyle(color: enabled ? Colors.white70 : Colors.white24, fontSize: 12)),
      ]),
    );
  }
}

class _CoachOverlay extends StatelessWidget {
  final VoidCallback onDone;
  const _CoachOverlay({required this.onDone});

  @override
  Widget build(BuildContext context) {
    Widget row(IconData i, Color c, String title, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            CircleAvatar(radius: 22, backgroundColor: c.withValues(alpha: 0.18), child: Icon(i, color: c)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16)),
                Text(sub, style: const TextStyle(color: Colors.white70, fontSize: 13)),
              ]),
            ),
          ]),
        );
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xE6000000),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.swipe, color: Colors.white, size: 56),
              const SizedBox(height: 12),
              const Text(
                'How it works',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 16),
              row(Icons.arrow_forward, _keepColor, 'Swipe right to keep', 'It won\'t be shown again'),
              row(Icons.arrow_back, _trashColor, 'Swipe left to trash', 'Nothing is deleted until you review the list'),
              row(Icons.arrow_upward, _skipColor, 'Swipe up to skip', 'Decide later; it comes back in a future batch'),
              row(Icons.touch_app_outlined, Colors.white, 'Tap to zoom', 'Check faces and details before you decide'),
              const SizedBox(height: 20),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: onDone,
                child: const Text('Start swiping'),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
