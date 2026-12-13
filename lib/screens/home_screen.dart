import 'package:flutter/material.dart';

import '../services/file_bin.dart';
import '../services/progress_store.dart';
import '../utils/format.dart';
import '../widgets/dialogs.dart';
import 'bin_screen.dart';
import 'events_screen.dart';
import 'files_screen.dart';
import 'swipe_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final store = ProgressStore.instance;

  @override
  void initState() {
    super.initState();
    FileBin.purgeOld();
  }

  Future<void> _editGoal() async {
    const options = [100, 250, 500, 1000, 2000, 5000];
    final picked = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Photos per batch'),
        children: [
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, o),
              child: Row(
                children: [
                  Expanded(child: Text('$o')),
                  if (o == store.goal) const Icon(Icons.check, size: 20),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null) store.setGoal(picked);
  }

  void _open(Widget screen) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('SwipeClean')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Card(
              color: scheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    _Stat(label: 'Reviewed', value: '${store.reviewed.length + store.trashedCount}'),
                    _Stat(label: 'Trashed', value: '${store.trashedCount}'),
                    _Stat(label: 'Cleaned', value: formatBytes(store.cleanedBytes)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _FeatureCard(
              icon: Icons.swipe,
              title: 'Swipe through your gallery',
              body: 'Oldest photos first, ${store.goal} per batch. '
                  'Swipe right to keep, left to trash, up to skip.',
              actions: [
                FilledButton.icon(
                  onPressed: () => _open(const SwipeScreen()),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Continue'),
                ),
                TextButton(onPressed: _editGoal, child: Text('Batch: ${store.goal}')),
              ],
              footer: store.pending.isEmpty
                  ? null
                  : Row(
                      children: [
                        Icon(Icons.schedule, size: 18, color: scheme.error),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${store.pending.length} waiting for Trash (${formatBytes(store.pendingBytes)})',
                          ),
                        ),
                        TextButton(
                          onPressed: () => commitPendingTrash(context),
                          child: const Text('Move now'),
                        ),
                      ],
                    ),
            ),
            _FeatureCard(
              icon: Icons.collections_outlined,
              title: 'Events and look-alikes',
              body: 'Weddings, parties and trips are grouped, and similar shots '
                  'are stacked. Pick the keepers and trash the rest at once.',
              actions: [
                FilledButton.tonalIcon(
                  onPressed: () => _open(const EventsScreen()),
                  icon: const Icon(Icons.auto_awesome_mosaic_outlined),
                  label: const Text('Open events'),
                ),
              ],
            ),
            _FeatureCard(
              icon: Icons.folder_open_outlined,
              title: 'Deep storage clean',
              body: 'Scan every folder for big files, WhatsApp leftovers, old '
                  'downloads, APKs, duplicates and empty folders.',
              actions: [
                FilledButton.tonalIcon(
                  onPressed: () => _open(const FilesScreen()),
                  icon: const Icon(Icons.manage_search),
                  label: const Text('Scan storage'),
                ),
              ],
            ),
            _FeatureCard(
              icon: Icons.delete_outline,
              title: 'Files bin',
              body: 'Files you remove from the storage scan wait here for '
                  '${FileBin.keepDays} days before they are deleted.',
              actions: [
                OutlinedButton(
                  onPressed: () => _open(const BinScreen()),
                  child: const Text('Open bin'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    return Expanded(
      child: Column(
        children: [
          Text(value, style: t.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: color)),
          const SizedBox(height: 2),
          Text(label, style: t.bodySmall?.copyWith(color: color)),
        ],
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final List<Widget> actions;
  final Widget? footer;

  const _FeatureCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.actions,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(title, style: t.titleMedium)),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: t.bodyMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
            if (footer != null) ...[const Divider(height: 24), footer!],
          ],
        ),
      ),
    );
  }
}
