import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// A photo or video waiting to be sent to the system Trash.
class PendingItem {
  final String id;
  final bool isVideo;
  final int size;

  const PendingItem({required this.id, required this.isVideo, required this.size});

  Map<String, dynamic> toJson() => {'id': id, 'v': isVideo, 's': size};

  factory PendingItem.fromJson(Map<String, dynamic> j) => PendingItem(
        id: j['id'] as String,
        isVideo: j['v'] as bool? ?? false,
        size: (j['s'] as num?)?.toInt() ?? 0,
      );
}

/// Remembers which photos you already reviewed, what is queued for Trash,
/// your batch size and totals. Saved to a small JSON file in app storage.
class ProgressStore extends ChangeNotifier {
  ProgressStore._();
  static final ProgressStore instance = ProgressStore._();

  final Set<String> reviewed = {};
  final Map<String, PendingItem> pending = {};
  int goal = 1000;
  int cleanedBytes = 0;
  int trashedCount = 0;

  File? _file;
  Timer? _saveTimer;

  int get pendingBytes => pending.values.fold(0, (s, e) => s + e.size);

  Future<void> load() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File('${dir.path}/progress.json');
      if (await _file!.exists()) {
        final m = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        reviewed.addAll((m['reviewed'] as List? ?? const []).cast<String>());
        for (final p in (m['pending'] as List? ?? const [])) {
          final item = PendingItem.fromJson(p as Map<String, dynamic>);
          pending[item.id] = item;
        }
        goal = (m['goal'] as num?)?.toInt() ?? 1000;
        cleanedBytes = (m['cleaned'] as num?)?.toInt() ?? 0;
        trashedCount = (m['trashed'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      // A broken file should never block the app; start fresh.
    }
  }

  void markKept(String id) {
    reviewed.add(id);
    _changed();
  }

  void undoKept(String id) {
    reviewed.remove(id);
    _changed();
  }

  void queueTrash(PendingItem item) {
    pending[item.id] = item;
    _changed();
  }

  void undoTrash(String id) {
    pending.remove(id);
    _changed();
  }

  /// Called after Android confirmed these ids went to the Trash.
  void commitDone(Iterable<String> ids) {
    for (final id in ids) {
      final item = pending.remove(id);
      if (item != null) {
        cleanedBytes += item.size;
        trashedCount++;
      }
    }
    _changed();
  }

  /// For items trashed outside the swipe queue (events screen).
  void addCleaned(int bytes, int count) {
    cleanedBytes += bytes;
    trashedCount += count;
    _changed();
  }

  void setGoal(int value) {
    goal = value;
    _changed();
  }

  void _changed() {
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), save);
  }

  Future<void> save() async {
    final f = _file;
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode({
        'reviewed': reviewed.toList(),
        'pending': pending.values.map((e) => e.toJson()).toList(),
        'goal': goal,
        'cleaned': cleanedBytes,
        'trashed': trashedCount,
      }));
    } catch (_) {}
  }
}
