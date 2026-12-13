import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'media_service.dart';

class StorageAccess {
  static String? _root;

  /// The phone's main storage, usually /storage/emulated/0.
  static Future<String> root() async {
    if (_root != null) return _root!;
    try {
      final d = await getExternalStorageDirectory();
      if (d != null) {
        final i = d.path.indexOf('/Android/');
        if (i > 0) return _root = d.path.substring(0, i);
      }
    } catch (_) {}
    return _root = '/storage/emulated/0';
  }

  static Future<bool> hasAccess() async {
    if (await MediaService.sdkInt() >= 30) {
      return Permission.manageExternalStorage.isGranted;
    }
    return Permission.storage.isGranted;
  }

  /// On Android 11+ this opens the "Allow access to manage all files" page.
  static Future<bool> request() async {
    final permission = await MediaService.sdkInt() >= 30
        ? Permission.manageExternalStorage
        : Permission.storage;
    final status = await permission.request();
    return status.isGranted;
  }
}
