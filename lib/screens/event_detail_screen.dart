import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../services/similarity.dart';
import '../utils/format.dart';
import '../widgets/asset_thumb.dart';
import '../widgets/dialogs.dart';
import '../widgets/media_viewer.dart';

class EventDetailScreen extends StatefulWidget {
  final PhotoEvent event;
  const EventDetailScreen({super.key, required this.event});

  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen> {
  late final List<AssetEntity> _assets = List.of(widget.event.assets);
  List<List<AssetEntity>>? _groups;
  double _progress = 0;
  final Set<String> _keep = {};
  final Map<String, int> _sizes = {};
  bool _receivedOnly = false;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _analyze();
    _loadSizes();
  }

  Future<void> _analyze() async {
    final groups = await similarGroups(_assets, onProgress: (done, total) {
      if (mounted) setState(() => _progress = done / total);
    });
    if (mounted) setState(() => _groups = groups);
  }

  Future<void> _loadSizes() async {
    for (var i = 0; i < _assets.length; i += 40) {
      final part = _assets.sublist(i, (i + 40).clamp(0, _assets.length));
      final sizes = await Future.wait(part.map(MediaService.fileSize));
      if (!mounted) return;
      setState(() {
        for (var j = 0; j < part.length; j++) {
          _sizes[part[j].id] = sizes[j];
        }
      });
    }
  }

  int _bytes(Iterable<AssetEntity> list) => list.fold(0, (s, a) => s + (_sizes[a.id] ?? 0));

  List<AssetEntity> _visible(Iterable<AssetEntity> list) =>
      _receivedOnly ? list.where(isReceived).toList() : list.toList();

  /// Highest resolution, then largest file (usually the least compressed).
  AssetEntity _best(List<AssetEntity> g) => g.reduce((a, b) {
        final pa = a.width * a.height, pb = b.width * b.height;
        if (pb != pa) return pb > pa ? b : a;
        return (_sizes[b.id] ?? 0) > (_sizes[a.id] ?? 0) ? b : a;
      });

  void _keepBest(List<AssetEntity> group) {
    final visible = _visible(group);
    if (visible.isEmpty) return;
    setState(() {
      _keep.removeAll(visible.map((a) => a.id));
      _keep.add(_best(visible).id);
    });
  }

  void _keepBestOfAllGroups() {
    for (final g in _groups ?? const <List<AssetEntity>>[]) {
      _keepBest(g);
    }
  }

  void _toggle(AssetEntity a) => setState(() {
        if (!_keep.remove(a.id)) _keep.add(a.id);
      });

  Future<void> _trash(List<AssetEntity> list, {bool everything = false}) async {
    final explanation = await trashExplanation();
    if (!mounted) return;
    final kept = _visible(_assets).length - list.length;
    final ok = await confirm(
      context,
      title: everything ? 'Trash all ${list.length} items?' : 'Trash ${list.length} items?',
      message: '${everything ? 'Nothing from this event is kept.' : 'You keep $kept.'} $explanation',
      action: 'Trash ${list.length}',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _working = true);
    try {
      final sizes = await Future.wait(list.map((a) async => _sizes[a.id] ?? await MediaService.fileSize(a)));
      final items = [
        for (var i = 0; i < list.length; i++)
          PendingItem(id: list[i].id, isVideo: list[i].type == AssetType.video, size: sizes[i]),
      ];
      final done = (await MediaService.moveToTrash(items)).toSet();
      final freed = items.where((e) => done.contains(e.id)).fold<int>(0, (s, e) => s + e.size);
      ProgressStore.instance.addCleaned(freed, done.length, done);
      if (!mounted) return;
      setState(() {
        _assets.removeWhere((a) => done.contains(a.id));
        _keep.removeWhere(done.contains);
        _groups = _groups
            ?.map((g) => g.where((a) => !done.contains(a.id)).toList())
            .where((g) => g.length >= 2)
            .toList();
      });
      showSnack(
        context,
        done.isEmpty ? 'Nothing was trashed.' : 'Trashed ${done.length} items (${formatBytes(freed)}).',
      );
      if (_assets.isEmpty) Navigator.pop(context);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not trash items: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final groups = _groups;
    final visibleAll = _visible(_assets);
    final toTrash = visibleAll.where((a) => !_keep.contains(a.id)).toList();
    final keptVisible = visibleAll.length - toTrash.length;
    final receivedCount = _assets.where(isReceived).length;
    final start = widget.event.start;

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Wrap(spacing: 8, children: [
            ChoiceChip(
              label: Text('All (${_assets.length})'),
              selected: !_receivedOnly,
              onSelected: (_) => setState(() => _receivedOnly = false),
            ),
            ChoiceChip(
              avatar: const Icon(Icons.call_received, size: 16),
              label: Text('Received ($receivedCount)'),
              selected: _receivedOnly,
              onSelected: receivedCount == 0 ? null : (_) => setState(() => _receivedOnly = true),
            ),
          ]),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            'Tap the photos you want to keep. Everything else shown goes to Trash. Long-press to view.',
            style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ),
    ];

    if (groups == null) {
      slivers.add(SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Finding look-alikes… ${(_progress * 100).round()}%', style: t.labelLarge),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _progress),
          ]),
        ),
      ));
      slivers.add(_grid(visibleAll));
    } else {
      final grouped = <String>{};
      for (final g in groups) {
        grouped.addAll(g.map((a) => a.id));
        final visible = _visible(g);
        if (visible.isEmpty) continue;
        slivers.add(_header(
          Icons.burst_mode_outlined,
          'Look-alikes',
          '${visible.length} similar shots',
          ActionChip(
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.star_outline, size: 16),
            label: const Text('Keep best'),
            onPressed: () => _keepBest(g),
          ),
        ));
        slivers.add(_grid(visible));
      }
      final others = _visible(_assets.where((a) => !grouped.contains(a.id)));
      if (others.isNotEmpty) {
        slivers.add(_header(
          Icons.photo_library_outlined,
          groups.isEmpty ? 'Photos' : 'Other photos',
          '${others.length}',
          null,
        ));
        slivers.add(_grid(others));
      }
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 16)));

    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(formatLongDate(start)),
          Text('${_assets.length} items · ${formatWeekdayTime(start)}', style: t.bodySmall),
        ]),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'best':
                  _keepBestOfAllGroups();
                case 'all':
                  setState(() => _keep.addAll(visibleAll.map((a) => a.id)));
                case 'none':
                  setState(_keep.clear);
                case 'trashAll':
                  _trash(visibleAll, everything: true);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'best',
                enabled: groups != null && groups.isNotEmpty,
                child: const Text('Keep best of every look-alike group'),
              ),
              const PopupMenuItem(value: 'all', child: Text('Keep all shown')),
              const PopupMenuItem(value: 'none', child: Text('Clear selection')),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'trashAll',
                enabled: visibleAll.isNotEmpty && !_working,
                child: Text('Trash everything shown', style: TextStyle(color: scheme.error)),
              ),
            ],
          ),
        ],
      ),
      body: CustomScrollView(slivers: slivers),
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [
                  const Icon(Icons.check_circle, size: 16, color: Color(0xFF00C853)),
                  const SizedBox(width: 4),
                  Text('Keeping $keptVisible', style: t.labelLarge),
                ]),
                const SizedBox(height: 2),
                Row(children: [
                  Icon(Icons.delete, size: 16, color: scheme.error),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      keptVisible == 0
                          ? 'Pick at least one to keep'
                          : '${toTrash.length} to trash · ${formatBytes(_bytes(toTrash))}',
                      overflow: TextOverflow.ellipsis,
                      style: t.labelLarge?.copyWith(color: scheme.error),
                    ),
                  ),
                ]),
              ]),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
                minimumSize: const Size(0, 48),
              ),
              onPressed: keptVisible == 0 || toTrash.isEmpty || _working ? null : () => _trash(toTrash),
              icon: _working
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.delete_sweep_outlined),
              label: Text('Trash ${toTrash.length}'),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _header(IconData icon, String title, String count, Widget? action) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 6),
        child: Row(children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Text(title, style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(width: 6),
          Text(count, style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          const Spacer(),
          if (action != null) action,
        ]),
      ),
    );
  }

  Widget _grid(List<AssetEntity> items) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => _tile(items[i]),
        ),
      );

  Widget _tile(AssetEntity a) {
    final kept = _keep.contains(a.id);
    final willTrash = _keep.isNotEmpty && !kept;
    return GestureDetector(
      onTap: () => _toggle(a),
      onLongPress: () => MediaViewer.open(context, a),
      child: AnimatedScale(
        scale: kept ? 0.92 : 1,
        duration: const Duration(milliseconds: 150),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(kept ? 14 : 8),
          child: Stack(fit: StackFit.expand, children: [
            AssetThumb(key: ValueKey(a.id), asset: a),
            if (willTrash) const ColoredBox(color: Color(0x80B71C1C)),
            if (willTrash)
              const Positioned(right: 4, bottom: 4, child: Icon(Icons.delete, size: 16, color: Colors.white)),
            if (kept)
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFF00C853), width: 3),
                ),
              ),
            if (kept)
              const Positioned(
                top: 4,
                right: 4,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: Color(0xFF00C853),
                  child: Icon(Icons.check, size: 15, color: Colors.white),
                ),
              ),
            if (isReceived(a))
              const Positioned(
                left: 4,
                top: 4,
                child: Icon(Icons.call_received, size: 14, color: Colors.white, shadows: [Shadow(blurRadius: 3)]),
              ),
          ]),
        ),
      ),
    );
  }
}
