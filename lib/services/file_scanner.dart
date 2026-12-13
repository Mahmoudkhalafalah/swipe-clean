import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class ScannedFile {
  final String path;
  final int size;
  final int modified; // milliseconds since epoch

  const ScannedFile(this.path, this.size, this.modified);

  String get name => path.substring(path.lastIndexOf('/') + 1);
  String get folder => path.substring(0, path.lastIndexOf('/'));
  DateTime get modifiedAt => DateTime.fromMillisecondsSinceEpoch(modified);

  String get ext {
    final n = name;
    final i = n.lastIndexOf('.');
    return i <= 0 ? '' : n.substring(i + 1).toLowerCase();
  }
}

class ScanResult {
  final String root;
  final List<ScannedFile> files;
  final List<String> emptyDirs;
  final List<List<ScannedFile>> duplicates;

  ScanResult(this.root, this.files, this.emptyDirs, this.duplicates);

  int get totalBytes => files.fold(0, (s, f) => s + f.size);

  /// Drop files that were moved to the bin or deleted.
  void removePaths(Set<String> paths) {
    files.removeWhere((f) => paths.contains(f.path));
    emptyDirs.removeWhere(paths.contains);
    for (final g in duplicates) {
      g.removeWhere((f) => paths.contains(f.path));
    }
    duplicates.removeWhere((g) => g.length < 2);
  }
}

class _ScanRequest {
  final SendPort port;
  final String root;
  final List<String> skip;
  const _ScanRequest(this.port, this.root, this.skip);
}

class _ScanError {
  final String message;
  const _ScanError(this.message);
}

/// Walks the whole storage in a background isolate.
/// [onProgress] gets short status lines like "Scanning… 12,000 files".
Future<ScanResult> scanStorage(
  String root, {
  required List<String> skip,
  required void Function(String status) onProgress,
}) async {
  final port = ReceivePort();
  final completer = Completer<ScanResult>();
  port.listen((msg) {
    if (msg is String) {
      onProgress(msg);
    } else if (msg is ScanResult) {
      completer.complete(msg);
      port.close();
    } else if (msg is _ScanError) {
      completer.completeError(msg.message);
      port.close();
    }
  });
  await Isolate.spawn(_scan, _ScanRequest(port.sendPort, root, skip));
  return completer.future;
}

void _scan(_ScanRequest req) {
  try {
    final files = <ScannedFile>[];
    final empty = <String>[];
    // Android/data and Android/obb are private to each app since Android 11.
    final skip = {'${req.root}/Android/data', '${req.root}/Android/obb', ...req.skip};

    void walk(Directory dir) {
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      // Empty folders directly under the root (Music, Alarms…) are system
      // defaults that Android recreates, so they are not worth listing.
      if (entries.isEmpty && dir.parent.path != req.root && dir.path != req.root) {
        empty.add(dir.path);
        return;
      }
      for (final e in entries) {
        if (e is Directory) {
          if (!skip.contains(e.path)) walk(e);
        } else if (e is File) {
          try {
            final st = e.statSync();
            files.add(ScannedFile(e.path, st.size, st.modified.millisecondsSinceEpoch));
            if (files.length % 500 == 0) req.port.send('Scanning… ${_n(files.length)} files');
          } catch (_) {}
        }
      }
    }

    walk(Directory(req.root));
    req.port.send('Scanned ${_n(files.length)} files. Looking for duplicates…');
    final dups = _findDuplicates(files, req.port);
    req.port.send(ScanResult(req.root, files, empty, dups));
  } catch (e) {
    req.port.send(_ScanError('Scan failed: $e'));
  }
}

/// Same size first (cheap), then a full MD5 to be sure they are identical.
List<List<ScannedFile>> _findDuplicates(List<ScannedFile> files, SendPort port) {
  const minSize = 256 * 1024;
  final bySize = <int, List<ScannedFile>>{};
  for (final f in files) {
    if (f.size >= minSize) bySize.putIfAbsent(f.size, () => []).add(f);
  }
  final candidates = bySize.values.where((g) => g.length > 1).toList();
  final total = candidates.fold<int>(0, (s, g) => s + g.length);
  var checked = 0;
  final result = <List<ScannedFile>>[];
  for (final group in candidates) {
    final byHash = <String, List<ScannedFile>>{};
    for (final f in group) {
      final h = _md5(f.path);
      checked++;
      if (checked % 20 == 0) port.send('Checking duplicates… $checked / $total');
      if (h != null) byHash.putIfAbsent(h, () => []).add(f);
    }
    result.addAll(byHash.values.where((g) => g.length > 1));
  }
  result.sort((a, b) => (b.first.size * (b.length - 1)).compareTo(a.first.size * (a.length - 1)));
  return result;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

String? _md5(String path) {
  RandomAccessFile? raf;
  try {
    final sink = _DigestSink();
    final input = md5.startChunkedConversion(sink);
    raf = File(path).openSync();
    final buffer = Uint8List(1 << 20);
    while (true) {
      final n = raf.readIntoSync(buffer);
      if (n <= 0) break;
      input.add(n == buffer.length ? buffer : Uint8List.sublistView(buffer, 0, n));
    }
    input.close();
    return sink.value?.toString();
  } catch (_) {
    return null;
  } finally {
    try {
      raf?.closeSync();
    } catch (_) {}
  }
}

String _n(int v) {
  final s = v.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}
