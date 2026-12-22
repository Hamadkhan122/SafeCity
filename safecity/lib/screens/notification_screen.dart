import '../widgets/pakistan_map_backdrop.dart';
import '../theme/app_appearance.dart';
import '../widgets/labeled_choice.dart';
import '../widgets/surface_section.dart';
import 'package:flutter/services.dart';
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
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool _saving = false;
  bool _refreshing = false;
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
  ThemeData get _theme => Theme.of(context);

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

  Future<void> _refresh() async {
    if (_refreshing || !mounted) return;
    setState(() => _refreshing = true);
    try {
      await _service.refreshFromServer();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not refresh alerts. Check your connection and retry.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            title: const Text('Notifications'),
            titleTextStyle: _theme.textTheme.titleLarge?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w800,
            ),
            systemOverlayStyle: _dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            actions: [
              IconButton(
                tooltip: _dark ? 'Light mode' : 'Dark mode',
                onPressed: () => AppAppearance.toggle(context),
                icon: Icon(
                  _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                ),
              ),
            ],
          ),
          body: PakistanMapBackdrop(
            child: SafeArea(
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
                return RefreshIndicator(
                  onRefresh: _refresh,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                          child: SurfaceSection(
                            title: 'Alert inbox',
                            children: [
                              Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    '${feed.unread} unread',
                                    style: TextStyle(
                                      color: colors.primary,
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  OutlinedButton(
                                    onPressed: _saving || feed.unread == 0
                                        ? null
                                        : () => _mark(
                                            items
                                                .where((n) => !n.isRead)
                                                .map((n) => n.id),
                                          ),
                                    child: const Text('Read all'),
                                  ),
                                ],
                              ),
                              Text(
                                '${items.length} available alerts · Read status on this device',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 12),
                              LabeledChoice(
                                label: 'Read status',
                                value: _filter,
                                options: const {
                                  'All': 'All alerts',
                                  'Unread': 'Unread',
                                  'Read': 'Read',
                                },
                                onChanged: (v) => setState(() => _filter = v),
                              ),
                              const SizedBox(height: 8),
                              LabeledChoice(
                                label: 'Incident category',
                                value: _category,
                                options: {for (final c in _categories) c: c},
                                onChanged: (v) => setState(() => _category = v),
                              ),
                              if (_refreshing) const LinearProgressIndicator(),
                              if (feed.fromCache)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    'Cached data / waiting for server confirmation',
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                children: [
                                  TextButton.icon(
                                    onPressed: _locating ? null : _locate,
                                    icon: const Icon(Icons.my_location),
                                    label: const Text('Update location'),
                                  ),
                                  TextButton(
                                    onPressed: _refreshing ? null : _refresh,
                                    child: const Text('Refresh alerts'),
                                  ),
                                ],
                              ),
                              Text(
                                _locationText,
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(18, 6, 18, 10),
                          child: Text(
                            '${visible.length} alerts',
                            style: _theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                      if (visible.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              feed.fromCache
                                  ? 'Waiting for alerts. Server data is not confirmed yet.'
                                  : 'No matching alerts. New incident alerts will appear here.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate((_, i) {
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
                            }, childCount: visible.length),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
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
