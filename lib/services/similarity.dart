import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:photo_manager/photo_manager.dart';

import 'media_service.dart';

/// A burst of photos taken close together (a wedding, a trip day, a party).
class PhotoEvent {
  final List<AssetEntity> assets;
  PhotoEvent(this.assets);

  DateTime get start => assets.first.createDateTime;
  DateTime get end => assets.last.createDateTime;
  int get receivedCount => assets.where(isReceived).length;
}

/// Splits the timeline wherever there is a gap longer than [gap].
/// [all] must be sorted oldest first. Returns newest events first.
List<PhotoEvent> buildEvents(
  List<AssetEntity> all, {
  Duration gap = const Duration(minutes: 45),
  int minSize = 15,
}) {
  final events = <PhotoEvent>[];
  var current = <AssetEntity>[];
  for (final a in all) {
    if (current.isNotEmpty && a.createDateTime.difference(current.last.createDateTime) > gap) {
      if (current.length >= minSize) events.add(PhotoEvent(current));
      current = <AssetEntity>[];
    }
    current.add(a);
  }
  if (current.length >= minSize) events.add(PhotoEvent(current));
  return events.reversed.toList();
}

/// Difference hash: a 64-bit fingerprint where similar pictures give
/// fingerprints that differ in only a few bits.
int? dHash(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final small = img.copyResize(decoded, width: 9, height: 8);
  var hash = 0;
  for (var y = 0; y < 8; y++) {
    for (var x = 0; x < 8; x++) {
      final left = _lum(small.getPixel(x, y));
      final right = _lum(small.getPixel(x + 1, y));
      hash = (hash << 1) | (left > right ? 1 : 0);
    }
  }
  return hash;
}

List<int?> _hashAll(List<Uint8List?> thumbs) =>
    [for (final b in thumbs) b == null ? null : dHash(b)];

double _lum(img.Pixel p) => 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;

int hamming(int a, int b) {
  final x = a ^ b;
  var count = 0;
  for (var i = 0; i < 64; i++) {
    count += (x >> i) & 1;
  }
  return count;
}

/// Groups look-alike photos (same scene, burst shots, re-sent copies).
/// Only compares each photo with the next [window] photos in time, which
/// keeps it fast even for a 500-photo wedding.
Future<List<List<AssetEntity>>> similarGroups(
  List<AssetEntity> assets, {
  void Function(int done, int total)? onProgress,
  int maxDistance = 10,
  int window = 20,
}) async {
  final hashes = <int?>[];
  const batch = 32;
  for (var i = 0; i < assets.length; i += batch) {
    final part = assets.sublist(i, min(i + batch, assets.length));
    final thumbs = await Future.wait(
      part.map((a) => a.thumbnailDataWithSize(const ThumbnailSize(64, 64), quality: 70)),
    );
    final partHashes = await compute(_hashAll, thumbs);
    hashes.addAll(partHashes);
    onProgress?.call(hashes.length, assets.length);
  }

  final n = assets.length;
  final parent = List<int>.generate(n, (i) => i);
  int find(int x) {
    while (parent[x] != x) {
      parent[x] = parent[parent[x]];
      x = parent[x];
    }
    return x;
  }

  for (var i = 0; i < n; i++) {
    final hi = hashes[i];
    if (hi == null) continue;
    for (var j = i + 1; j < min(i + window, n); j++) {
      final hj = hashes[j];
      if (hj == null) continue;
      if (hamming(hi, hj) <= maxDistance) parent[find(j)] = find(i);
    }
  }

  final buckets = <int, List<AssetEntity>>{};
  for (var i = 0; i < n; i++) {
    buckets.putIfAbsent(find(i), () => <AssetEntity>[]).add(assets[i]);
  }
  return buckets.values.where((g) => g.length >= 2).toList();
}
