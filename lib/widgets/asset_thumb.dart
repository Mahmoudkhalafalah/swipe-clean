import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

/// Square thumbnail with a small in-memory cache.
class AssetThumb extends StatefulWidget {
  final AssetEntity asset;
  final int size;

  const AssetThumb({super.key, required this.asset, this.size = 250});

  @override
  State<AssetThumb> createState() => _AssetThumbState();
}

class _AssetThumbState extends State<AssetThumb> {
  static final Map<String, Uint8List> _cache = {};
  Uint8List? _bytes;

  String get _key => '${widget.asset.id}_${widget.size}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AssetThumb old) {
    super.didUpdateWidget(old);
    if (old.asset.id != widget.asset.id || old.size != widget.size) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final key = _key;
    final cached = _cache[key];
    if (cached != null) {
      _bytes = cached;
      return;
    }
    final b = await widget.asset.thumbnailDataWithSize(
      ThumbnailSize(widget.size, widget.size),
      quality: 80,
    );
    if (b == null) return;
    if (_cache.length > 600) _cache.remove(_cache.keys.first);
    _cache[key] = b;
    if (mounted && key == _key) setState(() => _bytes = b);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (_bytes == null)
          ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest)
        else
          Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true),
        if (widget.asset.type == AssetType.video)
          const Positioned(
            right: 4,
            bottom: 4,
            child: Icon(Icons.play_circle_fill, color: Colors.white, size: 18),
          ),
      ],
    );
  }
}
