import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:photo_manager/photo_manager.dart';

import '../utils/format.dart';

/// Full-screen view of one photo with pinch-to-zoom. Videos get a play
/// button that opens the phone's video player.
class MediaViewer extends StatefulWidget {
  final AssetEntity asset;
  const MediaViewer({super.key, required this.asset});

  static Future<void> open(BuildContext context, AssetEntity asset) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => MediaViewer(asset: asset)));

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> {
  late final Future<Uint8List?> _image =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize(1440, 2560), quality: 92);

  Future<void> _play() async {
    final f = await widget.asset.file;
    if (f != null) await OpenFilex.open(f.path);
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(formatDateTime(widget.asset.createDateTime), style: const TextStyle(fontSize: 16)),
      ),
      body: FutureBuilder<Uint8List?>(
        future: _image,
        builder: (context, snap) {
          if (snap.data == null) {
            return snap.connectionState == ConnectionState.done
                ? const Center(child: Icon(Icons.broken_image_outlined, color: Colors.white38, size: 64))
                : const Center(child: CircularProgressIndicator());
          }
          return Stack(fit: StackFit.expand, children: [
            InteractiveViewer(
              maxScale: 6,
              child: Center(child: Image.memory(snap.data!, fit: BoxFit.contain, gaplessPlayback: true)),
            ),
            if (isVideo)
              Center(
                child: Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _play,
                    child: const Padding(
                      padding: EdgeInsets.all(16),
                      child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 56),
                    ),
                  ),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
