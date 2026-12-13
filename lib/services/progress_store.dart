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
  int goal = defaultGoal;
  int cleanedBytes = 0;
  int trashedCount = 0;

  /// Ids in the current batch, so "Continue" resumes the same batch.
  final List<String> batch = [];
  final Set<String> batchSkipped = {};
  bool coachSeen = false;

  static const defaultGoal = 100;
  static const goalOptions = [50, 100, 200, 500, 1000];

  File? _file;
  Timer? _saveTimer;

  int get pendingBytes => pending.values.fold(0, (s, e) => s + e.size);

  /// Decided (kept, queued, trashed) or skipped in this batch.
  bool isDone(String id) =>
      reviewed.contains(id) || pending.containsKey(id) || batchSkipped.contains(id);

  int get batchDone => batch.where(isDone).length;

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
        goal = (m['goal'] as num?)?.toInt() ?? defaultGoal;
        if ((m['v'] as num?) == null) goal = defaultGoal; // builds before v2 used 1000
        batch.addAll((m['batch'] as List? ?? const []).cast<String>());
        batchSkipped.addAll((m['skipped'] as List? ?? const []).cast<String>());
        coachSeen = m['coach'] as bool? ?? false;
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

  void startBatch(List<String> ids) {
    batch
      ..clear()
      ..addAll(ids);
    batchSkipped.clear();
    _changed();
  }

  void skip(String id) {
    batchSkipped.add(id);
    _changed();
  }

  void undoSkip(String id) {
    batchSkipped.remove(id);
    _changed();
  }

  void setCoachSeen() {
    coachSeen = true;
    _changed();
  }

  /// Called after Android confirmed these ids went to the Trash.
  void commitDone(Iterable<String> ids) {
    for (final id in ids) {
      reviewed.add(id); // gone from the gallery; counts as done in the batch
      final item = pending.remove(id);
      if (item != null) {
        cleanedBytes += item.size;
        trashedCount++;
      }
    }
    _changed();
  }

  /// For items trashed outside the swipe queue (events screen).
  void addCleaned(int bytes, int count, [Iterable<String> ids = const []]) {
    for (final id in ids) {
      pending.remove(id);
      reviewed.add(id);
    }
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
        'batch': batch,
        'skipped': batchSkipped.toList(),
        'coach': coachSeen,
        'v': 2,
      }));
    } catch (_) {}
  }
}
