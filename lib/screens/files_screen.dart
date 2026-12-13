import 'dart:io';

import 'package:flutter/material.dart';

import '../services/file_bin.dart';
import '../services/file_piles.dart';
import '../services/file_scanner.dart';
import '../services/storage_access.dart';
import '../utils/format.dart';
import '../widgets/dialogs.dart';
import 'bin_screen.dart';
import 'pile_screen.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> with WidgetsBindingObserver {
  bool? _hasAccess;
  bool _scanning = false;
  String _status = '';
  String? _error;
  ScanResult? _result;
  List<FilePile> _piles = [];
  List<CategoryTotal> _cats = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAccess();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the "All files access" settings page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _hasAccess == false) _checkAccess();
  }

  Future<void> _checkAccess() async {
    final ok = await StorageAccess.hasAccess();
    if (!mounted) return;
    setState(() => _hasAccess = ok);
  }

  Future<void> _requestAccess() async {
    final ok = await StorageAccess.request();
    if (!mounted) return;
    setState(() => _hasAccess = ok);
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
      _status = 'Starting…';
    });
    try {
      final root = await StorageAccess.root();
      final result = await scanStorage(
        root,
        skip: [await FileBin.dir()],
        onProgress: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _rebuild();
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _rebuild() {
    final r = _result;
    if (r == null) return;
    _piles = buildPiles(r);
    _cats = categorize(r);
  }

  void _onRemoved(Set<String> paths) {
    setState(() {
      _result?.removePaths(paths);
      _rebuild();
    });
  }

  void _openPile(FilePile pile) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PileScreen(pile: pile, onRemoved: _onRemoved)),
    );
  }

  void _openEmpty() {
    final r = _result;
    if (r == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => _EmptyFoldersScreen(folders: List.of(r.emptyDirs), root: r.root, onRemoved: _onRemoved)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Deep storage clean'),
        actions: [
          if (_result != null && !_scanning)
            IconButton(tooltip: 'Scan again', onPressed: _scan, icon: const Icon(Icons.refresh)),
          IconButton(
            tooltip: 'Files bin',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BinScreen())),
          ),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_hasAccess == null) return const Center(child: CircularProgressIndicator());
    if (_hasAccess == false) {
      return _CenteredMessage(
        icon: Icons.folder_off_outlined,
        text: 'To find forgotten files, SwipeClean needs "All files access". '
            'Android will open a settings page; switch it on and come back.\n\n'
            'Everything is scanned on your phone. Nothing is uploaded.',
        action: FilledButton(onPressed: _requestAccess, child: const Text('Allow access')),
      );
    }
    if (_scanning) {
      return _CenteredMessage(
        icon: Icons.manage_search,
        text: _status,
        action: const Padding(padding: EdgeInsets.only(top: 8), child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return _CenteredMessage(
        icon: Icons.error_outline,
        text: _error!,
        action: FilledButton(onPressed: _scan, child: const Text('Try again')),
      );
    }
    final r = _result;
    if (r == null) {
      return _CenteredMessage(
        icon: Icons.manage_search,
        text: 'Scan every folder on your phone and sort what you find into piles: '
            'big files, WhatsApp media, old downloads, APKs, duplicates and more. '
            'Biggest piles first.',
        action: FilledButton.icon(
          onPressed: _scan,
          icon: const Icon(Icons.play_arrow),
          label: const Text('Start scan'),
        ),
      );
    }

    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final total = r.totalBytes;
    final freeable = _piles.fold<int>(0, (s, p) => s + p.reclaimable);
    final tiles = <Widget>[
      for (final p in _piles)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: CircleAvatar(
            backgroundColor: pileColor(p.id).withValues(alpha: 0.15),
            foregroundColor: pileColor(p.id),
            child: Icon(p.icon),
          ),
          title: Text(p.title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(
            '${p.groups != null ? '${p.groups!.length} sets' : '${p.files.length} files'} · ${p.description}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Text(formatBytes(p.reclaimable), style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          onTap: () => _openPile(p),
        ),
      if (r.emptyDirs.isNotEmpty)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: CircleAvatar(
            backgroundColor: scheme.surfaceContainerHighest,
            foregroundColor: scheme.onSurfaceVariant,
            child: const Icon(Icons.folder_outlined),
          ),
          title: const Text('Empty folders', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text('${r.emptyDirs.length} folders with nothing inside'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _openEmpty,
        ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(TextSpan(children: [
                  TextSpan(text: formatBytes(total), style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                  TextSpan(
                    text: '  in ${r.files.length} files',
                    style: t.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ])),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: SizedBox(
                    height: 14,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final c in _cats)
                          if (total > 0 && c.bytes * 1000 ~/ total > 0)
                            Expanded(flex: c.bytes * 1000 ~/ total, child: ColoredBox(color: c.color)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  children: [
                    for (final c in _cats)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(color: c.color, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Text('${c.label} ${formatBytes(c.bytes)}', style: t.bodySmall),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
          child: Row(children: [
            Text('Piles to review', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            const Spacer(),
            if (freeable > 0)
              Text(
                'up to ${formatBytes(freeable)} to free',
                style: t.bodySmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
              ),
          ]),
        ),
        if (tiles.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Nothing obvious to clean. Nice!'),
          )
        else
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              for (var i = 0; i < tiles.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 72),
                tiles[i],
              ],
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
          child: Text(
            'Apps\' private folders (Android/data) can\'t be read since Android 11. '
            'Clear those from Settings › Apps › Storage.',
            style: t.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget action;
  const _CenteredMessage({required this.icon, required this.text, required this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            action,
          ],
        ),
      ),
    );
  }
}

class _EmptyFoldersScreen extends StatefulWidget {
  final List<String> folders;
  final String root;
  final void Function(Set<String>) onRemoved;
  const _EmptyFoldersScreen({required this.folders, required this.root, required this.onRemoved});

  @override
  State<_EmptyFoldersScreen> createState() => _EmptyFoldersScreenState();
}

class _EmptyFoldersScreenState extends State<_EmptyFoldersScreen> {
  late final List<String> _folders = widget.folders;
  late final Set<String> _selected = _folders.toSet();

  Future<void> _delete() async {
    final ok = await confirm(
      context,
      title: 'Delete ${_selected.length} empty folders?',
      message: 'They contain nothing, so no files are lost.',
      action: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    final removed = <String>{};
    for (final path in _selected) {
      try {
        await Directory(path).delete(); // not recursive: fails if not empty
        removed.add(path);
      } catch (_) {}
    }
    widget.onRemoved(removed);
    if (!mounted) return;
    setState(() {
      _folders.removeWhere(removed.contains);
      _selected.removeAll(removed);
    });
    showSnack(context, 'Deleted ${removed.length} folders.');
    if (_folders.isEmpty) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Empty folders')),
      body: ListView.builder(
        itemCount: _folders.length,
        itemBuilder: (context, i) {
          final path = _folders[i];
          return CheckboxListTile(
            value: _selected.contains(path),
            onChanged: (v) => setState(() => v == true ? _selected.add(path) : _selected.remove(path)),
            title: Text(path.substring(path.lastIndexOf('/') + 1)),
            subtitle: Text(path.replaceFirst(widget.root, ''), maxLines: 2, overflow: TextOverflow.ellipsis),
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _selected.isEmpty ? null : _delete,
            child: Text('Delete ${_selected.length} folders'),
          ),
        ),
      ),
    );
  }
}
