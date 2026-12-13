import 'package:flutter/material.dart';

import '../services/file_bin.dart';
import '../services/media_service.dart';
import '../services/progress_store.dart';
import '../utils/format.dart';
import 'bin_screen.dart';
import 'events_screen.dart';
import 'files_screen.dart';
import 'review_screen.dart';
import 'swipe_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final store = ProgressStore.instance;
  ({int total, int free})? _storage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FileBin.purgeOld();
    _loadStorage();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadStorage();
  }

  Future<void> _loadStorage() async {
    final s = await MediaService.storageInfo();
    if (mounted) setState(() => _storage = s);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    _loadStorage();
  }

  Future<void> _editGoal() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Photos per batch', style: Theme.of(c).textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Smaller batches are quicker to finish. Applies to your next batch.',
                style: Theme.of(c).textTheme.bodyMedium,
              ),
            ),
            for (final o in ProgressStore.goalOptions)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: Text('$o photos'),
                trailing: o == store.goal ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(c, o),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) store.setGoal(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            final inBatch = store.batch.isNotEmpty && store.batchDone < store.batch.length;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              children: [
                Row(children: [
                  Text('SwipeClean', style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Files bin',
                    onPressed: () => _open(const BinScreen()),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ]),
                const SizedBox(height: 8),
                StorageCard(storage: _storage, cleanedBytes: store.cleanedBytes),
                const SizedBox(height: 12),
                GalleryCard(
                  done: inBatch ? store.batchDone : 0,
                  total: inBatch ? store.batch.length : store.goal,
                  goal: store.goal,
                  pending: store.pending.length,
                  pendingBytes: store.pendingBytes,
                  onContinue: () => _open(const SwipeScreen()),
                  onReview: () => _open(const ReviewScreen()),
                  onEditGoal: _editGoal,
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text('More ways to clean', style: t.titleSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ),
                Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    _ToolTile(
                      icon: Icons.auto_awesome_mosaic_outlined,
                      color: const Color(0xFF7E57C2),
                      title: 'Events and look-alikes',
                      subtitle: 'Weddings, trips and burst shots, grouped',
                      onTap: () => _open(const EventsScreen()),
                    ),
                    const Divider(height: 1, indent: 72),
                    _ToolTile(
                      icon: Icons.folder_open_outlined,
                      color: const Color(0xFFEF6C00),
                      title: 'Deep storage clean',
                      subtitle: 'Big files, WhatsApp, downloads, duplicates',
                      onTap: () => _open(const FilesScreen()),
                    ),
                    const Divider(height: 1, indent: 72),
                    _ToolTile(
                      icon: Icons.restore_from_trash_outlined,
                      color: const Color(0xFF546E7A),
                      title: 'Files bin',
                      subtitle: 'Removed files, restorable for ${FileBin.keepDays} days',
                      onTap: () => _open(const BinScreen()),
                    ),
                  ]),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class StorageCard extends StatelessWidget {
  final ({int total, int free})? storage;
  final int cleanedBytes;
  const StorageCard({super.key, required this.storage, required this.cleanedBytes});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final s = storage;
    final frac = s == null || s.total == 0 ? 0.0 : (s.total - s.free) / s.total;
    final barColor = frac > 0.9
        ? scheme.error
        : (frac > 0.75 ? const Color(0xFFF9A825) : scheme.primary);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.smartphone, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text('Phone storage', style: t.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
            const Spacer(),
            if (s != null)
              Text(
                '${(frac * 100).round()}% used',
                style: t.labelLarge?.copyWith(color: barColor, fontWeight: FontWeight.w600),
              ),
          ]),
          const SizedBox(height: 10),
          if (s == null)
            Text('—', style: t.headlineMedium)
          else
            Text.rich(TextSpan(children: [
              TextSpan(text: formatBytes(s.free), style: t.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
              TextSpan(
                text: '  free of ${formatBytes(s.total)}',
                style: t.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ])),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: s == null ? null : frac,
              minHeight: 10,
              color: barColor,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          if (cleanedBytes > 0) ...[
            const SizedBox(height: 10),
            Row(children: [
              Icon(Icons.auto_awesome, size: 16, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text('You\'ve cleaned ${formatBytes(cleanedBytes)} with SwipeClean', style: t.bodySmall),
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}

class GalleryCard extends StatelessWidget {
  final int done, total, goal, pending, pendingBytes;
  final VoidCallback onContinue, onReview, onEditGoal;

  const GalleryCard({
    super.key,
    required this.done,
    required this.total,
    required this.goal,
    required this.pending,
    required this.pendingBytes,
    required this.onContinue,
    required this.onReview,
    required this.onEditGoal,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final p = total == 0 ? 0.0 : (done / total).clamp(0.0, 1.0);
    final started = done > 0;
    return Card(
      margin: EdgeInsets.zero,
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  'Gallery clean-up',
                  style: t.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer),
                ),
                const SizedBox(height: 4),
                Text(
                  started ? '$done of $total reviewed in this batch' : 'Oldest photos first, $total at a time',
                  style: t.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
                ),
                const SizedBox(height: 8),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.tune, size: 16),
                  label: Text('Batch size $goal'),
                  onPressed: onEditGoal,
                ),
              ]),
            ),
            SizedBox(
              width: 68,
              height: 68,
              child: Stack(fit: StackFit.expand, children: [
                CircularProgressIndicator(
                  value: p,
                  strokeWidth: 7,
                  strokeCap: StrokeCap.round,
                  backgroundColor: scheme.onPrimaryContainer.withValues(alpha: 0.12),
                ),
                Center(
                  child: Text(
                    '${(p * 100).round()}%',
                    style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer),
                  ),
                ),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), textStyle: t.titleMedium),
            onPressed: onContinue,
            icon: const Icon(Icons.swipe),
            label: Text(started ? 'Continue swiping' : 'Start swiping'),
          ),
          if (pending > 0) ...[
            const SizedBox(height: 10),
            Material(
              color: scheme.surface.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onReview,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(children: [
                    Icon(Icons.delete_sweep_outlined, color: scheme.error),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('$pending waiting for Trash · ${formatBytes(pendingBytes)}', style: t.bodyMedium),
                    ),
                    Text('Review', style: t.labelLarge?.copyWith(color: scheme.primary)),
                    Icon(Icons.chevron_right, color: scheme.primary),
                  ]),
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final VoidCallback onTap;

  const _ToolTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.15),
        foregroundColor: color,
        child: Icon(icon),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
