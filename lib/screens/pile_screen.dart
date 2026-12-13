import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';

import '../services/file_bin.dart';
import '../services/file_piles.dart';
import '../services/file_scanner.dart';
import '../utils/format.dart';
import '../widgets/dialogs.dart';

enum _Sort { largest, oldest }

class PileScreen extends StatefulWidget {
  final FilePile pile;
  final void Function(Set<String> paths) onRemoved;

  const PileScreen({super.key, required this.pile, required this.onRemoved});

  @override
  State<PileScreen> createState() => _PileScreenState();
}

class _PileScreenState extends State<PileScreen> {
  late List<ScannedFile> _files = List.of(widget.pile.files);
  late List<List<ScannedFile>>? _groups =
      widget.pile.groups?.map((g) => List.of(g)..sort((a, b) => a.modified.compareTo(b.modified))).toList();
  final Set<String> _selected = {};
  bool _working = false;
  _Sort _sort = _Sort.largest;

  bool get _isDuplicates => _groups != null;

  @override
  void initState() {
    super.initState();
    // For duplicates: keep the oldest copy (usually the original), select the rest.
    for (final g in _groups ?? const <List<ScannedFile>>[]) {
      _selected.addAll(g.skip(1).map((f) => f.path));
    }
  }

  int get _selectedBytes =>
      _files.where((f) => _selected.contains(f.path)).fold(0, (s, f) => s + f.size);

  void _applySort() {
    setState(() {
      _files.sort(_sort == _Sort.largest
          ? (a, b) => b.size.compareTo(a.size)
          : (a, b) => a.modified.compareTo(b.modified));
    });
  }

  void _toggle(ScannedFile f) => setState(() {
        if (!_selected.remove(f.path)) _selected.add(f.path);
      });

  Future<void> _move() async {
    final chosen = _files.where((f) => _selected.contains(f.path)).toList();
    final ok = await confirm(
      context,
      title: 'Move ${chosen.length} files to the bin?',
      message: 'You can restore them from the Files bin for ${FileBin.keepDays} days. '
          'The ${formatBytes(_selectedBytes)} is freed when the bin is emptied.',
      action: 'Move to bin',
    );
    if (!ok) return;
    setState(() => _working = true);
    try {
      final moved = (await FileBin.moveToBin(chosen)).toSet();
      widget.onRemoved(moved);
      if (!mounted) return;
      setState(() {
        _files = _files.where((f) => !moved.contains(f.path)).toList();
        _selected.removeAll(moved);
        _groups = _groups
            ?.map((g) => g.where((f) => !moved.contains(f.path)).toList())
            .where((g) => g.length >= 2)
            .toList();
      });
      final failed = chosen.length - moved.length;
      showSnack(context, 'Moved ${moved.length} files to the bin${failed > 0 ? ' ($failed could not be moved)' : ''}.');
    } catch (e) {
      if (mounted) showSnack(context, 'Could not move files: $e');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final allSelected = _files.isNotEmpty && _selected.length == _files.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.pile.title),
        actions: [
          if (!_isDuplicates)
            PopupMenuButton<_Sort>(
              icon: const Icon(Icons.sort),
              initialValue: _sort,
              onSelected: (s) {
                _sort = s;
                _applySort();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: _Sort.largest, child: Text('Largest first')),
                PopupMenuItem(value: _Sort.oldest, child: Text('Oldest first')),
              ],
            ),
          if (!_isDuplicates)
            IconButton(
              tooltip: allSelected ? 'Select none' : 'Select all',
              icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
              onPressed: () => setState(() {
                if (allSelected) {
                  _selected.clear();
                } else {
                  _selected.addAll(_files.map((f) => f.path));
                }
              }),
            ),
        ],
      ),
      body: _files.isEmpty
          ? const Center(child: Text('All clean here.'))
          : _isDuplicates
              ? _duplicatesList()
              : ListView.builder(
                  itemCount: _files.length,
                  itemBuilder: (context, i) => _row(_files[i]),
                ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _selected.isEmpty || _working ? null : _move,
            icon: _working
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.delete_outline),
            label: Text('Move ${_selected.length} to bin · ${formatBytes(_selectedBytes)}'),
          ),
        ),
      ),
    );
  }

  Widget _duplicatesList() {
    final groups = _groups!;
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final g = groups[i];
        return Card(
          margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(
                  '${g.length} copies · ${formatBytes(g.first.size)} each',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              for (final f in g) _row(f, showKeep: true),
            ],
          ),
        );
      },
    );
  }

  Widget _row(ScannedFile f, {bool showKeep = false}) {
    final selected = _selected.contains(f.path);
    final folder = f.folder.replaceFirst(RegExp(r'^/storage/emulated/0'), '');
    return ListTile(
      leading: Checkbox(value: selected, onChanged: (_) => _toggle(f)),
      title: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${formatBytes(f.size)} · ${formatDate(f.modifiedAt)}'
        '${showKeep && !selected ? ' · kept' : ''}\n${folder.isEmpty ? '/' : folder}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: true,
      trailing: GestureDetector(
        onTap: () => OpenFilex.open(f.path),
        child: _FileThumb(file: f),
      ),
      onTap: () => _toggle(f),
    );
  }
}

class _FileThumb extends StatelessWidget {
  final ScannedFile file;
  const _FileThumb({required this.file});

  IconData get _icon {
    final e = file.ext;
    if (videoExts.contains(e)) return Icons.movie_outlined;
    if (audioExts.contains(e)) return Icons.audiotrack_outlined;
    if (apkExts.contains(e)) return Icons.android;
    if (archiveExts.contains(e)) return Icons.folder_zip_outlined;
    if (e == 'pdf') return Icons.picture_as_pdf_outlined;
    if (docExts.contains(e)) return Icons.description_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 52,
        height: 52,
        child: imageExts.contains(file.ext) && file.ext != 'heic' && file.ext != 'heif'
            ? Image.file(
                File(file.path),
                fit: BoxFit.cover,
                cacheWidth: 120,
                errorBuilder: (_, __, ___) => ColoredBox(color: bg, child: Icon(_icon)),
              )
            : ColoredBox(color: bg, child: Icon(_icon)),
      ),
    );
  }
}
