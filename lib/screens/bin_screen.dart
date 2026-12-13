import 'package:flutter/material.dart';

import '../services/file_bin.dart';
import '../services/storage_access.dart';
import '../utils/format.dart';
import '../widgets/dialogs.dart';

class BinScreen extends StatefulWidget {
  const BinScreen({super.key});

  @override
  State<BinScreen> createState() => _BinScreenState();
}

class _BinScreenState extends State<BinScreen> {
  List<BinEntry>? _entries;
  final Set<String> _selected = {};
  bool _working = false;
  bool _noAccess = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!await StorageAccess.hasAccess()) {
      if (mounted) setState(() => _noAccess = true);
      return;
    }
    final list = await FileBin.entries();
    list.sort((a, b) => b.trashedAt.compareTo(a.trashedAt));
    if (!mounted) return;
    setState(() {
      _entries = list;
      _selected.removeWhere((n) => !list.any((e) => e.binName == n));
    });
  }

  List<BinEntry> get _chosen => (_entries ?? []).where((e) => _selected.contains(e.binName)).toList();

  Future<void> _restore() async {
    setState(() => _working = true);
    final n = await FileBin.restore(_chosen);
    _selected.clear();
    await _load();
    if (!mounted) return;
    setState(() => _working = false);
    showSnack(context, 'Restored $n files to where they were.');
  }

  Future<void> _deleteForever(List<BinEntry> items) async {
    final bytes = items.fold<int>(0, (s, e) => s + e.size);
    final ok = await confirm(
      context,
      title: 'Delete ${items.length} files forever?',
      message: 'This frees ${formatBytes(bytes)} and cannot be undone.',
      action: 'Delete forever',
      destructive: true,
    );
    if (!ok) return;
    setState(() => _working = true);
    await FileBin.deleteForever(items);
    _selected.clear();
    await _load();
    if (!mounted) return;
    setState(() => _working = false);
    showSnack(context, 'Freed ${formatBytes(bytes)}.');
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final total = (entries ?? []).fold<int>(0, (s, e) => s + e.size);
    return Scaffold(
      appBar: AppBar(
        title: Text(entries == null || entries.isEmpty ? 'Files bin' : 'Files bin · ${formatBytes(total)}'),
        actions: [
          if (entries != null && entries.isNotEmpty)
            TextButton(
              onPressed: _working ? null : () => _deleteForever(entries),
              child: const Text('Empty bin'),
            ),
        ],
      ),
      body: _noAccess
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Allow "All files access" from Deep storage clean first.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : entries == null
              ? const Center(child: CircularProgressIndicator())
              : entries.isEmpty
                  ? const Center(child: Text('The bin is empty.'))
                  : ListView.builder(
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final e = entries[i];
                        final folder = e.original
                            .substring(0, e.original.lastIndexOf('/'))
                            .replaceFirst(RegExp(r'^/storage/emulated/0'), '');
                        return CheckboxListTile(
                          value: _selected.contains(e.binName),
                          onChanged: (v) => setState(
                            () => v == true ? _selected.add(e.binName) : _selected.remove(e.binName),
                          ),
                          title: Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${formatBytes(e.size)} · ${e.daysLeft} days left\nfrom ${folder.isEmpty ? '/' : folder}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          isThreeLine: true,
                        );
                      },
                    ),
      bottomNavigationBar: _selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _working ? null : _restore,
                        icon: const Icon(Icons.restore),
                        label: Text('Restore ${_selected.length}'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _working ? null : () => _deleteForever(_chosen),
                        icon: const Icon(Icons.delete_forever_outlined),
                        label: const Text('Delete'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
