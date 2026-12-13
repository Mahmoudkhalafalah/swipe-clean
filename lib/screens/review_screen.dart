import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../services/progress_store.dart';
import '../utils/format.dart';
import '../widgets/asset_thumb.dart';
import '../widgets/dialogs.dart';
import '../widgets/media_viewer.dart';

/// Everything swiped left, before it goes to the Trash. Tap a photo to
/// keep it after all; long-press to look at it full screen.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({super.key});

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  final store = ProgressStore.instance;
  List<AssetEntity>? _assets;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ids = store.pending.keys.toList();
    final found = await Future.wait(ids.map(AssetEntity.fromId));
    final list = <AssetEntity>[];
    for (var i = 0; i < ids.length; i++) {
      final a = found[i];
      if (a == null) {
        store.undoTrash(ids[i]); // already gone from the gallery
      } else {
        list.add(a);
      }
    }
    if (mounted) setState(() => _assets = list);
  }

  void _keepInstead(AssetEntity a) {
    store.undoTrash(a.id);
    store.markKept(a.id);
    setState(() => _assets!.remove(a));
  }

  Future<void> _commit() async {
    await commitPendingTrash(context);
    if (!mounted) return;
    setState(() => _assets = _assets!.where((a) => store.pending.containsKey(a.id)).toList());
    if (_assets!.isEmpty) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final assets = _assets;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text('Waiting for Trash · ${store.pending.length}')),
        body: assets == null
            ? const Center(child: CircularProgressIndicator())
            : assets.isEmpty
                ? const Center(child: Text('Nothing waiting for Trash.'))
                : Column(children: [
                    Container(
                      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(children: [
                        Icon(Icons.info_outline, color: scheme.onSecondaryContainer),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Tap a photo to keep it instead. Long-press to view it. '
                            'The rest go to Android\'s Trash, restorable for 30 days.',
                            style: TextStyle(color: scheme.onSecondaryContainer),
                          ),
                        ),
                      ]),
                    ),
                    Expanded(
                      child: GridView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                        ),
                        itemCount: assets.length,
                        itemBuilder: (context, i) {
                          final a = assets[i];
                          final size = store.pending[a.id]?.size ?? 0;
                          return GestureDetector(
                            onTap: () => _keepInstead(a),
                            onLongPress: () => MediaViewer.open(context, a),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Stack(fit: StackFit.expand, children: [
                                AssetThumb(key: ValueKey(a.id), asset: a),
                                const Positioned(
                                  top: 6,
                                  right: 6,
                                  child: CircleAvatar(
                                    radius: 13,
                                    backgroundColor: Colors.black54,
                                    child: Icon(Icons.undo, size: 15, color: Colors.white),
                                  ),
                                ),
                                if (size > 0)
                                  Positioned(
                                    left: 6,
                                    bottom: 6,
                                    child: Text(
                                      formatBytes(size),
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        shadows: [Shadow(blurRadius: 4)],
                                      ),
                                    ),
                                  ),
                              ]),
                            ),
                          );
                        },
                      ),
                    ),
                  ]),
        bottomNavigationBar: store.pending.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: scheme.error,
                      foregroundColor: scheme.onError,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _commit,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: Text('Move ${store.pending.length} to Trash · ${formatBytes(store.pendingBytes)}'),
                  ),
                ),
              ),
      ),
    );
  }
}
