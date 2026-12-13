import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:photo_manager/photo_manager.dart';

import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../utils/format.dart';
import '../widgets/dialogs.dart';
import '../widgets/permission_needed.dart';

enum SwipeKind { keep, trash, skip }

class _HistoryEntry {
  final SwipeKind kind;
  final AssetEntity asset;
  const _HistoryEntry(this.kind, this.asset);
}

class SwipeScreen extends StatefulWidget {
  const SwipeScreen({super.key});

  @override
  State<SwipeScreen> createState() => _SwipeScreenState();
}

class _SwipeScreenState extends State<SwipeScreen> with SingleTickerProviderStateMixin {
  final store = ProgressStore.instance;
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220));

  List<AssetEntity> _session = [];
  int _index = 0;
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

  Future<void> _load() async {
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
    final session = all
        .where((a) => !store.reviewed.contains(a.id) && !store.pending.containsKey(a.id))
        .take(store.goal)
        .toList();
    if (!mounted) return;
    setState(() {
      _session = session;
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
    if (kind == SwipeKind.trash) {
      final bytes = await _sizeFor(asset);
      store.queueTrash(PendingItem(id: asset.id, isVideo: asset.type == AssetType.video, size: bytes));
    } else if (kind == SwipeKind.keep) {
      store.markKept(asset.id);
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
    final last = _history.removeLast();
    switch (last.kind) {
      case SwipeKind.keep:
        store.undoKept(last.asset.id);
      case SwipeKind.trash:
        store.undoTrash(last.asset.id);
      case SwipeKind.skip:
        break;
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

  Future<void> _openVideo(AssetEntity a) async {
    final f = await a.file;
    if (f != null) await OpenFilex.open(f.path);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(_loadingText),
            ],
          ),
        ),
      );
    }
    if (_denied) return const PermissionNeeded();

    _prefetch();
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(_done ? 'Batch finished' : '${_index + 1} / ${_session.length}'),
          actions: [
            if (store.pending.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.tonalIcon(
                  onPressed: () => commitPendingTrash(context),
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: Text('${store.pending.length}'),
                ),
              ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: LinearProgressIndicator(
              value: _session.isEmpty ? 1 : _index / _session.length,
              minHeight: 3,
              backgroundColor: Colors.white12,
            ),
          ),
        ),
        body: _done ? _buildFinished() : _buildDeck(),
      ),
    );
  }

  Widget _buildDeck() {
    final current = _session[_index];
    final next = _index + 1 < _session.length ? _session[_index + 1] : null;
    final width = MediaQuery.sizeOf(context).width;

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              if (next != null)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Transform.scale(
                      scale: 0.95,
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
                  onTap: current.type == AssetType.video ? () => _openVideo(current) : null,
                  child: AnimatedBuilder(
                    animation: _anim,
                    builder: (context, child) {
                      final offset = _flyAnim?.value ?? _drag;
                      return Transform.translate(
                        offset: offset,
                        child: Transform.rotate(
                          angle: offset.dx / 1200,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [child!, _labels(offset, width)],
                          ),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: _MediaCard(
                        key: ValueKey(current.id),
                        asset: current,
                        image: _imageFor(current),
                        size: _sizeFor(current),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const Text(
          'Right: keep  ·  Left: trash  ·  Up: skip',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _RoundButton(
                  icon: Icons.close,
                  color: Colors.redAccent,
                  size: 64,
                  tooltip: 'Trash',
                  onTap: () => _decide(SwipeKind.trash),
                ),
                _RoundButton(
                  icon: Icons.undo,
                  color: Colors.white70,
                  size: 48,
                  tooltip: 'Undo',
                  onTap: _history.isEmpty ? null : _undo,
                ),
                _RoundButton(
                  icon: Icons.arrow_upward,
                  color: Colors.amberAccent,
                  size: 48,
                  tooltip: 'Skip for now',
                  onTap: () => _decide(SwipeKind.skip),
                ),
                _RoundButton(
                  icon: Icons.favorite,
                  color: Colors.greenAccent,
                  size: 64,
                  tooltip: 'Keep',
                  onTap: () => _decide(SwipeKind.keep),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _labels(Offset o, double width) {
    final p = (o.dx.abs() / (width * 0.28)).clamp(0.0, 1.0);
    final up = (-o.dy / 160).clamp(0.0, 1.0);
    return IgnorePointer(
      child: Stack(
        children: [
          if (o.dx > 0)
            Positioned(
              top: 48,
              left: 36,
              child: Opacity(opacity: p, child: const _Stamp('KEEP', Colors.greenAccent, -0.25)),
            ),
          if (o.dx < 0)
            Positioned(
              top: 48,
              right: 36,
              child: Opacity(opacity: p, child: const _Stamp('TRASH', Colors.redAccent, 0.25)),
            ),
          if (o.dx.abs() < 60 && o.dy < 0)
            Positioned(
              bottom: 120,
              left: 0,
              right: 0,
              child: Center(
                child: Opacity(opacity: up, child: const _Stamp('SKIP', Colors.amberAccent, 0)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFinished() {
    final kept = _history.where((h) => h.kind == SwipeKind.keep).length;
    final trashed = _history.where((h) => h.kind == SwipeKind.trash).length;
    final skipped = _history.where((h) => h.kind == SwipeKind.skip).length;
    final allDone = _session.isEmpty;
    const white = TextStyle(color: Colors.white);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(allDone ? Icons.check_circle_outline : Icons.celebration,
                size: 72, color: Colors.amberAccent),
            const SizedBox(height: 16),
            Text(
              allDone ? 'All caught up' : 'Batch done!',
              style: Theme.of(context).textTheme.headlineSmall?.merge(white),
            ),
            const SizedBox(height: 8),
            Text(
              allDone
                  ? 'Every photo in your gallery has been reviewed.'
                  : 'Kept $kept  ·  Trash $trashed  ·  Skipped $skipped',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 24),
            if (store.pending.isNotEmpty) ...[
              FilledButton.icon(
                onPressed: () => commitPendingTrash(context),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text('Move ${store.pending.length} to Trash (${formatBytes(store.pendingBytes)})'),
              ),
              const SizedBox(height: 12),
            ],
            if (!allDone)
              OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () {
                  setState(() {
                    _loading = true;
                    _images.clear();
                    _sizes.clear();
                  });
                  _load();
                },
                child: const Text('Start next batch'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back home'),
            ),
          ],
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: const Color(0xFF151515),
        child: Stack(
          fit: StackFit.expand,
          children: [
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
                  decoration: BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                  child: Padding(
                    padding: EdgeInsets.all(12),
                    child: Icon(Icons.play_arrow, color: Colors.white, size: 48),
                  ),
                ),
              ),
            if (dimmed) const ColoredBox(color: Colors.black38),
            if (!dimmed)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 32, 16, 14),
                    child: DefaultTextStyle(
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  formatDateTime(asset.createDateTime),
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                                ),
                                const SizedBox(height: 2),
                                FutureBuilder<int>(
                                  future: size,
                                  builder: (context, s) => Text(
                                    [
                                      sourceLabel(asset),
                                      if (s.hasData && s.data! > 0) formatBytes(s.data!),
                                      if (isVideo) formatDuration(asset.duration),
                                    ].join('  ·  '),
                                    style: const TextStyle(color: Colors.white70),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isReceived(asset))
                            const Chip(
                              visualDensity: VisualDensity.compact,
                              avatar: Icon(Icons.call_received, size: 16),
                              label: Text('Received'),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Stamp extends StatelessWidget {
  final String text;
  final Color color;
  final double angle;
  const _Stamp(this.text, this.color, this.angle);

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: angle,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 4),
          borderRadius: BorderRadius.circular(10),
          color: Colors.black26,
        ),
        child: Text(
          text,
          style: TextStyle(color: color, fontSize: 34, fontWeight: FontWeight.w900, letterSpacing: 2),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final String tooltip;
  final VoidCallback? onTap;

  const _RoundButton({
    required this.icon,
    required this.color,
    required this.size,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white10,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: enabled ? color : Colors.white24, size: size * 0.48),
          ),
        ),
      ),
    );
  }
}
