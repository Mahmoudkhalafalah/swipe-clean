import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import 'progress_store.dart';

/// Folders that usually hold photos other people sent you.
const _receivedHints = [
  'whatsapp', 'telegram', 'download', 'messenger', 'instagram', 'facebook',
  'viber', 'bluetooth', 'shareit', 'snapchat', 'signal', 'imo',
];

bool isReceived(AssetEntity a) {
  final p = (a.relativePath ?? '').toLowerCase();
  return _receivedHints.any(p.contains);
}

String sourceLabel(AssetEntity a) {
  if (isReceived(a)) {
    final p = (a.relativePath ?? '').toLowerCase();
    if (p.contains('whatsapp')) return 'WhatsApp';
    if (p.contains('telegram')) return 'Telegram';
    if (p.contains('download')) return 'Downloads';
    return 'Received';
  }
  final parts = (a.relativePath ?? '').split('/').where((s) => s.isNotEmpty).toList();
  return parts.isEmpty ? 'Gallery' : parts.last;
}

class MediaService {
  static const _channel = MethodChannel('swipeclean/media');
  static List<AssetEntity>? _cache;
  static DateTime? _cacheTime;
  static int? _sdk;

  static Future<int> sdkInt() async {
    if (!Platform.isAndroid) return 0;
    return _sdk ??= await _channel.invokeMethod<int>('sdkInt') ?? 0;
  }

  /// Android 11+ has a real system Trash (restorable for 30 days).
  static Future<bool> supportsTrash() async => await sdkInt() >= 30;

  static Future<bool> requestAccess() async {
    final ps = await PhotoManager.requestPermissionExtend();
    return ps.hasAccess;
  }

  static Future<void> openSettings() => PhotoManager.openSetting();

  static void invalidate() => _cache = null;

  /// Every photo and video, oldest first.
  static Future<List<AssetEntity>> loadAll({void Function(int loaded, int total)? onProgress}) async {
    final cached = _cache;
    if (cached != null &&
        _cacheTime != null &&
        DateTime.now().difference(_cacheTime!) < const Duration(minutes: 5)) {
      return cached;
    }
    final paths = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      onlyAll: true,
      filterOption: FilterOptionGroup(
        orders: [const OrderOption(type: OrderOptionType.createDate, asc: true)],
      ),
    );
    final out = <AssetEntity>[];
    if (paths.isNotEmpty) {
      final all = paths.first;
      final total = await all.assetCountAsync;
      const page = 1000;
      for (var start = 0; start < total; start += page) {
        out.addAll(await all.getAssetListRange(start: start, end: min(start + page, total)));
        onProgress?.call(out.length, total);
      }
    }
    _cache = out;
    _cacheTime = DateTime.now();
    return out;
  }

  static Future<int> fileSize(AssetEntity a) async {
    try {
      final f = await a.file;
      return f == null ? 0 : await f.length();
    } catch (_) {
      return 0;
    }
  }

  /// Sends items to the system Trash and returns the ids that actually went.
  /// On Android 10 and older there is no Trash, so items are deleted.
  static Future<List<String>> moveToTrash(List<PendingItem> items) async {
    final done = <String>[];
    if (items.isEmpty) return done;
    if (await supportsTrash()) {
      // Android shows one dialog per request; chunk to stay under binder limits.
      const chunkSize = 300;
      for (var i = 0; i < items.length; i += chunkSize) {
        final chunk = items.sublist(i, min(i + chunkSize, items.length));
        final res = await _channel.invokeMethod<String>('trash', {
          'items': [
            for (final e in chunk) {'id': e.id, 'type': e.isVideo ? 'video' : 'image'},
          ],
        });
        if (res != 'ok') break;
        done.addAll(chunk.map((e) => e.id));
      }
    } else {
      done.addAll(await PhotoManager.editor.deleteWithIds(items.map((e) => e.id).toList()));
    }
    if (done.isNotEmpty) invalidate();
    return done;
  }

  /// (total, free) bytes of internal storage, or null if unavailable.
  static Future<({int total, int free})?> storageInfo() async {
    if (!Platform.isAndroid) return null;
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('storageInfo');
      if (m == null) return null;
      return (total: (m['total'] as num).toInt(), free: (m['free'] as num).toInt());
    } catch (_) {
      return null;
    }
  }

  static Future<void> scanPaths(List<String> paths) async {
    if (paths.isEmpty || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('scanFiles', {'paths': paths});
    } catch (_) {}
  }
}
