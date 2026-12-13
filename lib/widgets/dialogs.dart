import 'package:flutter/material.dart';

import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../utils/format.dart';

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: Theme.of(c).colorScheme.error,
                  foregroundColor: Theme.of(c).colorScheme.onError,
                )
              : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return result == true;
}

Future<String> trashExplanation() async {
  if (await MediaService.supportsTrash()) {
    return 'They go to Android\'s Trash, where you can restore them from your '
        'Gallery app for 30 days. The space is freed when that Trash is emptied.';
  }
  return 'Your Android version has no Trash, so they will be deleted permanently.';
}

void showSnack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Sends everything queued by swiping left to the system Trash.
Future<void> commitPendingTrash(BuildContext context) async {
  final store = ProgressStore.instance;
  final items = store.pending.values.toList();
  if (items.isEmpty) return;
  final explanation = await trashExplanation();
  if (!context.mounted) return;
  final ok = await confirm(
    context,
    title: 'Move ${items.length} items to Trash?',
    message: 'About ${formatBytes(store.pendingBytes)}. $explanation',
    action: 'Move to Trash',
    destructive: true,
  );
  if (!ok) return;
  try {
    final done = await MediaService.moveToTrash(items);
    store.commitDone(done);
    if (!context.mounted) return;
    showSnack(
      context,
      done.isEmpty ? 'Nothing was moved.' : 'Moved ${done.length} items to Trash.',
    );
  } catch (e) {
    if (context.mounted) showSnack(context, 'Could not move items: $e');
  }
}
