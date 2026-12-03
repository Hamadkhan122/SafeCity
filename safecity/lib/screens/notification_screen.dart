import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../models/notification_model.dart';
import '../services/notification_service.dart';
import '../widgets/notification_tile.dart';
import 'map_screen.dart';

class NotificationScreen extends StatefulWidget {
  const NotificationScreen({super.key});
  @override
  State<NotificationScreen> createState() => _NotificationScreenState();
}

class _NotificationScreenState extends State<NotificationScreen> {
  final _service = NotificationService();
  late Stream<NotificationFeed> _stream;
  bool _dark = false;
  bool _saving = false;
  bool _locating = false;
  Position? _position;
  String _locationText = 'Distance unavailable';
  String _filter = 'All';
  String _category = 'All categories';
  static const _categories = [
    'All categories',
    'Accident',
    'Fire',
    'Fight',
    'Harassment',
    'Road Damage',
  ];
  ThemeData get _theme => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF2563EB),
      brightness: _dark ? Brightness.dark : Brightness.light,
    ),
  );

  @override
  void initState() {
    super.initState();
    _stream = _service.feedStream();
    _locate();
  }

  Future<void> _locate() async {
    if (_locating) return;
    setState(() {
      _locating = true;
      _locationText = 'Finding your location...';
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Location disabled');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError('Location permission unavailable');
      }
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      setState(() {
        _position = p;
        _locationText = 'Distances from your location';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _position = null;
          _locationText = 'Distance unavailable - tap to retry';
        });
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  double? _distance(NotificationModel n) {
    final p = _position;
    if (p == null ||
        !n.hasLocation ||
        DateTime.now().difference(p.timestamp) > const Duration(minutes: 5)) {
      return null;
    }
    return Geolocator.distanceBetween(
      p.latitude,
      p.longitude,
      n.latitude,
      n.longitude,
    );
  }

  Future<void> _mark(Iterable<String> ids) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _service.markAllAsRead(ids);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Read status could not be saved. Please retry.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _open(NotificationModel n) async {
    if (_saving) return;
    if (!n.isRead) await _mark([n.id]);
    if (!mounted) return;
    if (n.hasLocation) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => MapScreen(
            focusLat: n.latitude,
            focusLng: n.longitude,
            focusTitle: n.title,
            focusSnippet: n.message,
          ),
        ),
      );
    } else {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => Theme(
          data: _theme,
          child: AlertDialog(
            title: Text(n.title),
            content: Text('${n.message}\n\nLocation unavailable.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      );
    }
  }

  void _retry() => setState(() => _stream = _service.feedStream());

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          backgroundColor: _dark
              ? const Color(0xFF0B1220)
              : const Color(0xFFF4F7FC),
          appBar: AppBar(
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            title: const Text(
              'Notifications',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              IconButton(
                tooltip: _dark ? 'Light mode' : 'Dark mode',
                onPressed: () => setState(() => _dark = !_dark),
                icon: Icon(
                  _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: StreamBuilder<NotificationFeed>(
              stream: _stream,
              builder: (context, snap) {
                if (snap.hasError) {
                  return _state(
                    context,
                    Icons.cloud_off_outlined,
                    'Unable to load alerts',
                    'Check your connection or account permissions.',
                    action: _retry,
                  );
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final feed = snap.data!;
                final items = feed.items;
                final visible = items
                    .where(
                      (n) =>
                          (_filter == 'All' ||
                              (_filter == 'Unread' ? !n.isRead : n.isRead)) &&
                          (_category == 'All categories' ||
                              n.category == _category),
                    )
                    .toList();
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10254C),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'YOUR ALERT INBOX',
                              style: TextStyle(
                                color: Color(0xFFB9CBE7),
                                fontSize: 11,
                                letterSpacing: 1.2,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${feed.unread}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 32,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      const Text(
                                        'Unread alerts',
                                        style: TextStyle(
                                          color: Color(0xFFB9CBE7),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _saving || feed.unread == 0
                                      ? null
                                      : () => _mark(
                                          items
                                              .where((n) => !n.isRead)
                                              .map((n) => n.id),
                                        ),
                                  icon: const Icon(Icons.done_all, size: 18),
                                  label: const Text('Read all'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '${items.length} available alerts · Read status on this device',
                              style: const TextStyle(
                                color: Color(0xFFB9CBE7),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: SegmentedButton<String>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(value: 'All', label: Text('All')),
                                ButtonSegment(
                                  value: 'Unread',
                                  label: Text('Unread'),
                                ),
                                ButtonSegment(
                                  value: 'Read',
                                  label: Text('Read'),
                                ),
                              ],
                              selected: {_filter},
                              onSelectionChanged: (v) =>
                                  setState(() => _filter = v.first),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _category,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                isDense: true,
                                border: OutlineInputBorder(),
                                prefixIcon: Icon(Icons.filter_list),
                              ),
                              items: _categories
                                  .map(
                                    (c) => DropdownMenuItem(
                                      value: c,
                                      child: Text(
                                        c,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v != null) setState(() => _category = v);
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: _locationText,
                            onPressed: _locating ? null : _locate,
                            icon: const Icon(Icons.my_location),
                          ),
                          IconButton(
                            tooltip: 'Refresh alerts',
                            onPressed: _retry,
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                    ),
                    if (feed.fromCache)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                        child: Text(
                          'Cached data / waiting for server confirmation',
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${visible.length} alerts',
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Flexible(
                            child: Text(
                              _locationText,
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: visible.isEmpty
                          ? _state(
                              context,
                              Icons.notifications_none_rounded,
                              feed.fromCache
                                  ? 'Waiting for alerts'
                                  : 'No matching alerts',
                              feed.fromCache
                                  ? 'Server data is not confirmed yet.'
                                  : 'New incident alerts will appear here.',
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                              itemCount: visible.length,
                              itemBuilder: (_, i) {
                                final n = visible[i];
                                return NotificationTile(
                                  key: ValueKey(n.id),
                                  notification: n,
                                  distanceMeters: _distance(n),
                                  onTap: () => _open(n),
                                  onMarkRead: _saving
                                      ? null
                                      : () => _mark([n.id]),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    ),
  );

  Widget _state(
    BuildContext context,
    IconData icon,
    String title,
    String message, {
    VoidCallback? action,
  }) {
    final c = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: c.primary),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: c.onSurface,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            if (action != null) ...[
              const SizedBox(height: 14),
              FilledButton(onPressed: action, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}
