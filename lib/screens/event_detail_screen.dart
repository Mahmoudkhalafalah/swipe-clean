import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../services/similarity.dart';
import '../utils/format.dart';
import '../widgets/asset_thumb.dart';
import '../widgets/dialogs.dart';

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
  bool _receivedOnly = false;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _analyze();
  }

  Future<void> _analyze() async {
    final groups = await similarGroups(_assets, onProgress: (done, total) {
      if (mounted) setState(() => _progress = done / total);
    });
    if (mounted) setState(() => _groups = groups);
  }

  List<AssetEntity> _visible(Iterable<AssetEntity> list) =>
      _receivedOnly ? list.where(isReceived).toList() : list.toList();

  AssetEntity _best(List<AssetEntity> g) =>
      g.reduce((a, b) => b.width * b.height > a.width * a.height ? b : a);

  void _keepBestOfGroups() {
    final groups = _groups;
    if (groups == null) return;
    setState(() {
      for (final g in groups) {
        final visible = _visible(g);
        if (visible.isEmpty) continue;
        _keep.removeAll(visible.map((a) => a.id));
        _keep.add(_best(visible).id);
      }
    });
  }

  void _toggle(AssetEntity a) => setState(() {
        if (!_keep.remove(a.id)) _keep.add(a.id);
      });

  Future<void> _trash(List<AssetEntity> list) async {
    final explanation = await trashExplanation();
    if (!mounted) return;
    final kept = _visible(_assets).length - list.length;
    final ok = await confirm(
      context,
      title: 'Trash ${list.length} items?',
      message: 'You keep $kept. $explanation',
      action: 'Trash ${list.length}',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _working = true);
    try {
      final sizes = await Future.wait(list.map(MediaService.fileSize));
      final items = [
        for (var i = 0; i < list.length; i++)
          PendingItem(id: list[i].id, isVideo: list[i].type == AssetType.video, size: sizes[i]),
      ];
      final done = (await MediaService.moveToTrash(items)).toSet();
      final freed = items.where((e) => done.contains(e.id)).fold<int>(0, (s, e) => s + e.size);
      final store = ProgressStore.instance;
      store.addCleaned(freed, done.length);
      for (final id in done) {
        store.pending.remove(id);
      }
      if (!mounted) return;
      setState(() {
        _assets.removeWhere((a) => done.contains(a.id));
        _keep.removeWhere(done.contains);
        _groups = _groups
            ?.map((g) => g.where((a) => !done.contains(a.id)).toList())
            .where((g) => g.length >= 2)
            .toList();
      });
      showSnack(context, done.isEmpty ? 'Nothing was trashed.' : 'Trashed ${done.length} items (${formatBytes(freed)}).');
      if (_assets.isEmpty) Navigator.pop(context);
    } catch (e) {
      if (mounted) showSnack(context, 'Could not trash items: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _preview(AssetEntity a) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => _PreviewScreen(asset: a)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final groups = _groups;
    final visibleAll = _visible(_assets);
    final toTrash = visibleAll.where((a) => !_keep.contains(a.id)).toList();
    final keptVisible = visibleAll.length - toTrash.length;
    final receivedCount = _assets.where(isReceived).length;

    final slivers = <Widget>[];
    if (groups == null) {
      slivers.add(SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Finding look-alikes… ${(_progress * 100).round()}%'),
              const SizedBox(height: 6),
              LinearProgressIndicator(value: _progress),
            ],
          ),
        ),
      ));
      slivers.add(_grid(visibleAll));
    } else {
      final grouped = <String>{};
      var n = 0;
      for (final g in groups) {
        grouped.addAll(g.map((a) => a.id));
        final visible = _visible(g);
        if (visible.isEmpty) continue;
        n++;
        slivers.add(_header(
          'Look-alikes $n · ${visible.length}',
          action: TextButton(
            onPressed: () => setState(() {
              _keep.removeAll(visible.map((a) => a.id));
              _keep.add(_best(visible).id);
            }),
            child: const Text('Keep best'),
          ),
        ));
        slivers.add(_grid(visible));
      }
      final others = _visible(_assets.where((a) => !grouped.contains(a.id)));
      if (others.isNotEmpty) {
        slivers.add(_header(n == 0 ? 'Photos' : 'Other photos · ${others.length}'));
        slivers.add(_grid(others));
      }
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));

    return Scaffold(
      appBar: AppBar(
        title: Text(formatDate(widget.event.start)),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'best':
                  _keepBestOfGroups();
                case 'all':
                  setState(() => _keep.addAll(visibleAll.map((a) => a.id)));
                case 'none':
                  setState(_keep.clear);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'best',
                enabled: groups != null,
                child: const Text('Keep best of each look-alike group'),
              ),
              const PopupMenuItem(value: 'all', child: Text('Keep all shown')),
              const PopupMenuItem(value: 'none', child: Text('Clear selection')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                FilterChip(
                  label: Text('Received only ($receivedCount)'),
                  selected: _receivedOnly,
                  onSelected: receivedCount == 0 ? null : (v) => setState(() => _receivedOnly = v),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Tap the ones to keep. Everything else shown goes to Trash. Long-press to view.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 4),
          Expanded(child: CustomScrollView(slivers: slivers)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: toTrash.isEmpty || _working ? null : () => _trash(toTrash),
            icon: _working
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.delete_sweep_outlined),
            label: Text('Keep $keptVisible · Trash ${toTrash.length}'),
          ),
        ),
      ),
    );
  }

  Widget _header(String text, {Widget? action}) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          child: Row(
            children: [
              Expanded(child: Text(text, style: Theme.of(context).textTheme.titleSmall)),
              if (action != null) action,
            ],
          ),
        ),
      );

  Widget _grid(List<AssetEntity> items) => SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            mainAxisSpacing: 3,
            crossAxisSpacing: 3,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => _tile(items[i]),
        ),
      );

  Widget _tile(AssetEntity a) {
    final kept = _keep.contains(a.id);
    final anyKept = _keep.isNotEmpty;
    return GestureDetector(
      onTap: () => _toggle(a),
      onLongPress: () => _preview(a),
      child: Stack(
        fit: StackFit.expand,
        children: [
          AssetThumb(key: ValueKey(a.id), asset: a),
          if (anyKept && !kept) const ColoredBox(color: Colors.black45),
          if (kept)
            DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: Colors.greenAccent, width: 3)),
            ),
          if (kept)
            const Positioned(
              top: 4,
              right: 4,
              child: CircleAvatar(
                radius: 11,
                backgroundColor: Colors.green,
                child: Icon(Icons.check, size: 14, color: Colors.white),
              ),
            ),
          if (isReceived(a))
            const Positioned(
              left: 4,
              top: 4,
              child: Icon(Icons.call_received, size: 14, color: Colors.white70),
            ),
        ],
      ),
    );
  }
}

class _PreviewScreen extends StatelessWidget {
  final AssetEntity asset;
  const _PreviewScreen({required this.asset});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(formatDateTime(asset.createDateTime), style: const TextStyle(fontSize: 16)),
      ),
      body: FutureBuilder<Uint8List?>(
        future: asset.thumbnailDataWithSize(const ThumbnailSize(1440, 2560), quality: 90),
        builder: (context, snap) {
          if (snap.data == null) return const Center(child: CircularProgressIndicator());
          return InteractiveViewer(
            maxScale: 5,
            child: Center(child: Image.memory(snap.data!, fit: BoxFit.contain)),
          );
        },
      ),
    );
  }
}
