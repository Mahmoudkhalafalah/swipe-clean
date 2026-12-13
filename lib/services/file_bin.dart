import 'dart:convert';
import 'dart:io';

import 'file_scanner.dart';
import 'media_service.dart';
import 'storage_access.dart';

class BinEntry {
  final String binName;
  final String original;
  final int size;
  final int trashedAt;

  const BinEntry({
    required this.binName,
    required this.original,
    required this.size,
    required this.trashedAt,
  });

  String get name => original.substring(original.lastIndexOf('/') + 1);
  DateTime get trashedDate => DateTime.fromMillisecondsSinceEpoch(trashedAt);

  int get daysLeft {
    final age = DateTime.now().difference(trashedDate).inDays;
    return (FileBin.keepDays - age).clamp(0, FileBin.keepDays);
  }

  Map<String, dynamic> toJson() => {'b': binName, 'o': original, 's': size, 't': trashedAt};

  factory BinEntry.fromJson(Map<String, dynamic> j) => BinEntry(
        binName: j['b'] as String,
        original: j['o'] as String,
        size: (j['s'] as num).toInt(),
        trashedAt: (j['t'] as num).toInt(),
      );
}

/// The app's own recycle bin for files. Files are moved (not copied) into a
/// hidden folder, so you can restore them for [keepDays] days.
/// The space is only freed when the bin is emptied.
class FileBin {
  static const keepDays = 30;
  static const folderName = '.SwipeCleanBin';

  static Future<String> dir() async => '${await StorageAccess.root()}/$folderName';

  static Future<List<BinEntry>> entries() async {
    final d = await dir();
    final index = File('$d/index.json');
    if (!await index.exists()) return [];
    try {
      final list = jsonDecode(await index.readAsString()) as List;
      return list
          .map((e) => BinEntry.fromJson(e as Map<String, dynamic>))
          .where((e) => File('$d/${e.binName}').existsSync())
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<BinEntry> list) async {
    final d = await dir();
    await File('$d/index.json').writeAsString(jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  static Future<int> totalBytes() async =>
      (await entries()).fold<int>(0, (s, e) => s + e.size);

  /// Returns the original paths that were moved.
  static Future<List<String>> moveToBin(List<ScannedFile> files) async {
    final d = await dir();
    await Directory(d).create(recursive: true);
    final nomedia = File('$d/.nomedia');
    if (!await nomedia.exists()) await nomedia.create();

    final list = await entries();
    final moved = <String>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    var counter = 0;
    for (final f in files) {
      final name = '${now}_${counter++}_${f.name}';
      if (await _move(f.path, '$d/$name')) {
        list.add(BinEntry(binName: name, original: f.path, size: f.size, trashedAt: now));
        moved.add(f.path);
      }
    }
    await _save(list);
    await MediaService.scanPaths(moved);
    return moved;
  }

  static Future<int> restore(List<BinEntry> items) async {
    final d = await dir();
    final list = await entries();
    final restored = <String>[];
    for (final e in items) {
      var target = e.original;
      if (await File(target).exists()) {
        final slash = target.lastIndexOf('/');
        final dot = target.lastIndexOf('.');
        target = dot > slash
            ? '${target.substring(0, dot)} (restored)${target.substring(dot)}'
            : '$target (restored)';
      }
      await File(target).parent.create(recursive: true);
      if (await _move('$d/${e.binName}', target)) {
        list.removeWhere((x) => x.binName == e.binName);
        restored.add(target);
      }
    }
    await _save(list);
    await MediaService.scanPaths(restored);
    return restored.length;
  }

  static Future<void> deleteForever(List<BinEntry> items) async {
    final d = await dir();
    final list = await entries();
    final names = items.map((e) => e.binName).toSet();
    for (final name in names) {
      try {
        await File('$d/$name').delete();
      } catch (_) {}
    }
    list.removeWhere((e) => names.contains(e.binName));
    await _save(list);
  }

  /// Deletes items older than [keepDays]. Safe to call at every app start.
  static Future<void> purgeOld() async {
    try {
      if (!await StorageAccess.hasAccess()) return;
      if (!await Directory(await dir()).exists()) return;
      final list = await entries();
      final old = list.where((e) => e.daysLeft <= 0).toList();
      if (old.isNotEmpty) await deleteForever(old);
    } catch (_) {}
  }

  static Future<bool> _move(String from, String to) async {
    try {
      await File(from).rename(to);
      return true;
    } catch (_) {
      // Different storage volume (SD card): copy, then delete the original.
      try {
        await File(from).copy(to);
        await File(from).delete();
        return true;
      } catch (_) {
        try {
          await File(to).delete();
        } catch (_) {}
        return false;
      }
    }
  }
}
