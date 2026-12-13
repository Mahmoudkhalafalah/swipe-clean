import 'package:flutter/material.dart';

import '../services/media_service.dart';
import '../services/similarity.dart';
import '../utils/format.dart';
import '../widgets/asset_thumb.dart';
import '../widgets/permission_needed.dart';
import 'event_detail_screen.dart';

class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key});

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  List<PhotoEvent>? _events;
  bool _denied = false;
  String _status = 'Loading your gallery…';
  int _minSize = 15;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!await MediaService.requestAccess()) {
      setState(() => _denied = true);
      return;
    }
    final all = await MediaService.loadAll(onProgress: (n, t) {
      if (mounted) setState(() => _status = 'Loading your gallery… $n / $t');
    });
    if (!mounted) return;
    setState(() => _events = buildEvents(all, minSize: _minSize));
  }

  Future<void> _openEvent(PhotoEvent e) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EventDetailScreen(event: e)),
    );
    _load();
  }

  String _range(PhotoEvent e) {
    final s = e.start, end = e.end;
    if (s.year == end.year && s.month == end.month && s.day == end.day) {
      return '${formatDate(s)} · ${formatTime(s)}–${formatTime(end)}';
    }
    return '${formatDate(s)} – ${formatDate(end)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_denied) return const PermissionNeeded();
    final events = _events;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Events'),
        actions: [
          PopupMenuButton<int>(
            tooltip: 'Smallest event size',
            icon: const Icon(Icons.tune),
            initialValue: _minSize,
            onSelected: (v) {
              setState(() => _minSize = v);
              _load();
            },
            itemBuilder: (_) => [
              for (final v in [10, 15, 30, 60, 100])
                PopupMenuItem(value: v, child: Text('Events with $v+ photos')),
            ],
          ),
        ],
      ),
      body: events == null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [const CircularProgressIndicator(), const SizedBox(height: 16), Text(_status)],
              ),
            )
          : events.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'No events found. An event is $_minSize+ photos taken '
                      'or received close together.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: events.length,
                  itemBuilder: (context, i) {
                    final e = events[i];
                    final preview = e.assets.take(4).toList();
                    final received = e.receivedCount;
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      child: InkWell(
                        onTap: () => _openEvent(e),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(
                              height: 96,
                              child: Row(
                                children: [
                                  for (final a in preview)
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(right: 2),
                                        child: AssetThumb(key: ValueKey(a.id), asset: a, size: 200),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            ListTile(
                              title: Text(_range(e)),
                              subtitle: Text(
                                '${e.assets.length} items'
                                '${received > 0 ? ' · $received received' : ''}',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
