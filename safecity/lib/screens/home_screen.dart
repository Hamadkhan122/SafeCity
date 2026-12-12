import '../theme/app_appearance.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/sos_push_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'login_screen.dart';
import 'map_screen.dart';
import 'report_screen.dart';
import 'profile_screen.dart';
import 'sos_screen.dart';
import 'heatmap_screen.dart';
import 'notification_screen.dart';
import 'my_reports_screen.dart';
import 'incident_history_screen.dart';
import 'safetyscore_screen.dart';
import '../services/safety_score_service.dart';
import '../models/notification_model.dart';
import '../services/notification_service.dart';
import '../widgets/notification_badge.dart';
import '../widgets/notification_banner.dart';
import '../widgets/sos_chat_banner.dart';
import '../services/settings_service.dart';
import '../models/incident_model.dart';
import '../services/incident_status_service.dart';
import '../widgets/brand_logo.dart';
import '../widgets/premium_bottom_nav.dart';
import '../services/sos_push_navigation.dart';
import '../services/analytics_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final User? user = FirebaseAuth.instance.currentUser;
  final FirebaseFirestore firestore = FirebaseFirestore.instance;
  final NotificationService notificationService = NotificationService();

  int currentIndex = 0;
  String greeting = "";

  NotificationModel? _bannerNotification;
  String? _lastShownNotificationId;
  DateTime _screenOpenedAt = DateTime.now();
  StreamSubscription<NotificationModel?>? _notifSub;

  static const Map<String, IconData> _categoryIcons = {
    "Accident": Icons.car_crash,
    "Fire": Icons.local_fire_department,
    "Road Damage": Icons.construction,
    "Fight": Icons.front_hand,
    "Harassment": Icons.person_off,
  };

  static const Map<String, Color> _categoryColors = {
    "Accident": Colors.redAccent,
    "Fire": Colors.orangeAccent,
    "Road Damage": Colors.brown,
    "Fight": Colors.deepOrange,
    "Harassment": Colors.pinkAccent,
  };

  @override
  void initState() {
    super.initState();
    AnalyticsService.log(AnalyticsEvent.homeOpened);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        SosPushNavigation.homeReady();
      }
    });
    WidgetsBinding.instance.addObserver(this);
    setGreeting();
    _loadLastPosition();
    if (user != null) {
      _listenSafety();
    }
    _screenOpenedAt = DateTime.now();

    // Only show the banner for notifications created *after* this screen
    // opened, so old/past incidents don't pop a banner every time Home loads.
    _notifSub = notificationService.latestNotificationStream().listen((notif) {
      if (notif == null) return;
      if (notif.id == _lastShownNotificationId) return;

      _lastShownNotificationId = notif.id;

      if (notif.createdAt == null ||
          notif.createdAt!.isBefore(_screenOpenedAt)) {
        return;
      }

      // Settings -> Incident Alerts OFF: no banner.
      if (!AppSettings.incidentAlerts.value) return;

      if (mounted) {
        setState(() => _bannerNotification = notif);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifSub?.cancel();
    _reportsSub?.cancel();
    _votesSub?.cancel();
    _refreshTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        (currentIndex == 0 || currentIndex == 1)) {
      unawaited(_loadLastPosition());
    }
  }

  void setGreeting() {
    final hour = DateTime.now().hour;

    if (hour < 12) {
      greeting = "Good Morning";
    } else if (hour < 17) {
      greeting = "Good Afternoon";
    } else {
      greeting = "Good Evening";
    }
  }

  String currentDate() {
    final now = DateTime.now();

    const months = [
      "January",
      "February",
      "March",
      "April",
      "May",
      "June",
      "July",
      "August",
      "September",
      "October",
      "November",
      "December",
    ];

    return "${now.day} ${months[now.month - 1]}, ${now.year}";
  }

  String _relativeTime(Timestamp? ts) {
    if (ts == null) return "";
    final diff = DateTime.now().difference(ts.toDate());

    if (diff.inMinutes < 1) return "Just now";
    if (diff.inMinutes < 60) return "${diff.inMinutes} mins ago";
    if (diff.inHours < 24) return "${diff.inHours} hrs ago";
    return "${diff.inDays} day(s) ago";
  }

  static const _navy = Color(0xff081B35);
  ColorScheme get _colors => Theme.of(context).colorScheme;
  Color get _blue => _colors.primary;
  Color get _muted => _colors.onSurfaceVariant;
  Color get _ink => _colors.onSurface;
  Color get _surface => Theme.of(context).scaffoldBackgroundColor;
  Position? _lastPosition;
  bool _locating = false;
  bool _locationCached = false;
  String _locationMessage = 'Location not available';
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _reportsSub;
  StreamSubscription<Map<String, IncidentVotes>>? _votesSub;
  Timer? _refreshTimer;
  List<IncidentModel>? _reports;
  Map<String, IncidentVotes>? _votes;
  List<Map<String, dynamic>> _recent = [];
  bool _reportsError = false;
  bool _votesError = false;
  bool _reportsCached = false;

  void _listenSafety() {
    _reportsSub?.cancel();
    _votesSub?.cancel();
    _refreshTimer?.cancel();
    setState(() {
      _reportsCached = true;
      _votes = null;
      _votesError = false;
    });
    _reportsSub = firestore
        .collection('reports')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            if (!mounted) return;
            final models = <IncidentModel>[];
            final recent = <Map<String, dynamic>>[];
            for (final doc in snapshot.docs) {
              final data = doc.data();
              if (!SafetyScoreService.isPublicReport(data) ||
                  data['isTest'] == true) {
                continue;
              }
              try {
                final model = IncidentModel.tryFromDoc(doc);
                if (model != null &&
                    model.latitude.isFinite &&
                    model.longitude.isFinite &&
                    model.latitude.abs() <= 90 &&
                    model.longitude.abs() <= 180) {
                  models.add(model);
                }
              } catch (_) {
                // A malformed legacy report must not crash the dashboard.
              }
              recent.add(data);
            }
            recent.sort((a, b) {
              final x = a['createdAt'];
              final y = b['createdAt'];
              return (y is Timestamp ? y.millisecondsSinceEpoch : 0).compareTo(
                x is Timestamp ? x.millisecondsSinceEpoch : 0,
              );
            });
            setState(() {
              _reports = models;
              _recent = recent.take(5).toList();
              _reportsError = false;
              _reportsCached = snapshot.metadata.isFromCache;
            });
          },
          onError: (Object error) {
            debugPrint('REPORTS ERROR: $error');
            if (mounted) {
              setState(() => _reportsError = true);
            }
          },
        );
    _votesSub = IncidentStatusService.watchVotes().listen(
      (votes) {
        if (!mounted) return;
        setState(() {
          _votes = votes;
          _votesError = false;
        });
      },
      onError: (Object error) {
        if (mounted) setState(() => _votesError = true);
      },
    );
    _refreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;

      setState(setGreeting);

      if (currentIndex == 0 || currentIndex == 1) {
        _loadLastPosition();
      }
    });
  }

  Future<void> _loadLastPosition({bool request = false}) async {
    if (!mounted || _locating) return;

    setState(() => _locating = true);

    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) {
          setState(() {
            _lastPosition = null;
            _locationCached = true;
            _locationMessage = 'Turn on location services';
          });
        }
        return;
      }

      var permission = await Geolocator.checkPermission();

      if (request && permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _lastPosition = null;
            _locationCached = true;

            _locationMessage = permission == LocationPermission.deniedForever
                ? 'Allow location in device settings'
                : 'Location permission needed';
          });
        }
        return;
      }

      final cached = await Geolocator.getLastKnownPosition();

      if (cached != null && mounted && _lastPosition == null) {
        setState(() {
          _lastPosition = cached;
          _locationCached = true;
        });
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );

      if (mounted) {
        setState(() {
          _lastPosition = position;
          _locationCached = false;
          _locationMessage = 'Current location';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          final p = _lastPosition;
          final stillFresh =
              !_locationCached &&
              p != null &&
              DateTime.now().difference(p.timestamp) <=
                  const Duration(minutes: 5);
          _locationMessage = stillFresh
              ? 'Using recent GPS fix'
              : 'Could not get location';
          _locationCached = !stillFresh;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _locating = false);
      }
    }
  }

  SafetyResult? _displayAreaSafety;

  SafetyResult? _calculateAreaSafety() {
    final position = _lastPosition;
    final reports = _reports;
    final votes = _votes;

    if (position == null ||
        reports == null ||
        _reportsError ||
        _reportsCached ||
        _locationCached) {
      return null;
    }

    if (DateTime.now().difference(position.timestamp) >
        const Duration(minutes: 5)) {
      return null;
    }

    final incidents = votes == null || _votesError
        ? reports
        : IncidentStatusService.applyStatus(reports, votes);

    return SafetyScoreService.scoreAt(
      lat: position.latitude,
      lng: position.longitude,
      incidents: incidents,
      radiusMeters: SafetyScoreService.defaultRadiusMeters,
    );
  }

  void _open(Widget screen) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
  }

  String _distanceText(Map<String, dynamic> data) {
    final p = _lastPosition;
    final lat = data['latitude'];
    final lng = data['longitude'];
    if (p == null ||
        lat is! num ||
        lng is! num ||
        !lat.isFinite ||
        !lng.isFinite ||
        lat.abs() > 90 ||
        lng.abs() > 180) {
      return '';
    }
    final d = Geolocator.distanceBetween(
      p.latitude,
      p.longitude,
      lat.toDouble(),
      lng.toDouble(),
    );
    return d < 1000
        ? '${d.toStringAsFixed(0)} m away'
        : '${(d / 1000).toStringAsFixed(1)} km away';
  }

  Widget _panel({
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(16),
  }) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: _colors.surface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _colors.outlineVariant),
    ),
    child: child,
  );

  Widget _action(
    IconData icon,
    String title,
    String subtitle,
    Color color,
    VoidCallback tap,
  ) => Material(
    color: _colors.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: _colors.outlineVariant),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(icon, color: color, size: 25),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                color: _ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(color: _muted, fontSize: 12)),
          ],
        ),
      ),
    ),
  );

  Widget _section(String title, [Widget? action]) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: _ink,
            fontSize: 21,
            fontWeight: FontWeight.w800,
            letterSpacing: -.5,
          ),
        ),
      ),
      if (action != null) action,
    ],
  );

  Widget _header() => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _navy,
      borderRadius: BorderRadius.circular(24),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const BrandLogo(size: 48),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'SafeCity',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Change app theme',
              color: Colors.white,
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
              onPressed: () => AppAppearance.toggle(context),
            ),
            NotificationBadge(notificationService: notificationService),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          greeting,
          style: const TextStyle(color: Color(0xffB9C9E0), fontSize: 14),
        ),
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _profileStream,
          builder: (context, snap) {
            final name = (snap.data?.data()?['fullName'] ?? '')
                .toString()
                .trim();
            return Text(
              name.isNotEmpty ? name : (user?.email ?? 'SafeCity User'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 23,
                fontWeight: FontWeight.w800,
              ),
            );
          },
        ),
        const SizedBox(height: 6),
        Text(
          currentDate(),
          style: const TextStyle(color: Color(0xffB9C9E0), fontSize: 12),
        ),
      ],
    ),
  );

  late final Stream<DocumentSnapshot<Map<String, dynamic>>>? _profileStream =
      user == null
      ? null
      : firestore.collection('users').doc(user!.uid).snapshots();

  Widget _safetyCard() {
    final result = _displayAreaSafety;
    final provisional = _votesError || _votes == null;

    final color = result == null
        ? const Color(0xff9CAEC6)
        : provisional
        ? const Color(0xffFBBF24)
        : switch (result.level) {
            SafetyLevel.safe => const Color(0xff34D399),
            SafetyLevel.moderate => const Color(0xffFBBF24),
            SafetyLevel.unsafe => const Color(0xffFCA5A5),
          };

    final message = _reportsError
        ? 'Could not load incident reports.'
        : _reportsCached
        ? 'Offline report data. Live score unavailable.'
        : _lastPosition == null || _locationCached
        ? 'Refresh your location to calculate a score.'
        : _reports == null
        ? 'Loading incident data...'
        : 'Refresh your location for an updated score.';

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _navy,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Opacity(
              opacity: .10,
              child: Image.asset(
                'assets/branding/city_map.png',
                fit: BoxFit.cover,
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      color: Color(0xff93C5FD),
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Area Safety Score',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 6),

                const Text(
                  '1 km radius · Report-based estimate',
                  style: TextStyle(color: Color(0xffB9C9E0), fontSize: 12),
                ),

                const SizedBox(height: 22),

                Row(
                  children: [
                    SizedBox(
                      width: 104,
                      height: 104,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: TweenAnimationBuilder<double>(
                              tween: Tween(
                                begin: 0,
                                end: (result?.score ?? 0) / 100,
                              ),
                              duration: const Duration(milliseconds: 700),
                              builder: (context, value, _) =>
                                  CircularProgressIndicator(
                                    value: value,
                                    strokeWidth: 8,
                                    strokeCap: StrokeCap.round,
                                    backgroundColor: const Color(0xff30445E),
                                    color: color,
                                  ),
                            ),
                          ),

                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                result?.score.toString() ?? '--',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const Text(
                                '/ 100',
                                style: TextStyle(
                                  color: Color(0xffB9C9E0),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 16),

                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            result == null
                                ? 'Not available'
                                : provisional
                                ? 'Estimated score'
                                : result.label,
                            style: TextStyle(
                              color: color,
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),

                          const SizedBox(height: 6),

                          Text(
                            result == null
                                ? message
                                : '${result.incidentCount} distinct incidents counted in score',
                            style: const TextStyle(
                              color: Color(0xffD5E1EF),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                if (result != null && provisional) ...[
                  const SizedBox(height: 18),

                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xffFBBF24).withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0xffFBBF24).withValues(alpha: .25),
                      ),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline,
                          color: Color(0xffFBBF24),
                          size: 19,
                        ),

                        SizedBox(width: 10),

                        Expanded(
                          child: Text(
                            'Clearance status unavailable. '
                            'This provisional score is based on '
                            'available incident reports.',
                            style: TextStyle(
                              color: Color(0xffFBBF24),
                              fontSize: 12,
                              height: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 18),

                const Text(
                  'Based on available reports, '
                  'not a guarantee of safety.',
                  style: TextStyle(color: Color(0xffB9C9E0), fontSize: 12),
                ),

                const SizedBox(height: 8),

                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => _goToTab(1),
                      child: const Text(
                        'Live map',
                        style: TextStyle(color: Color(0xff93C5FD)),
                      ),
                    ),

                    TextButton(
                      onPressed: () => _open(const SafetyScoreScreen()),
                      child: const Text(
                        'Explore areas',
                        style: TextStyle(color: Color(0xff93C5FD)),
                      ),
                    ),

                    if (_reportsError || _votesError)
                      TextButton(
                        onPressed: _listenSafety,
                        child: const Text(
                          'Retry data',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _locationCard() {
    final p = _lastPosition;
    final stale =
        p != null &&
        DateTime.now().difference(p.timestamp) > const Duration(minutes: 5);
    return _panel(
      child: Row(
        children: [
          Icon(Icons.my_location, color: _blue),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _locating
                      ? 'Getting location...'
                      : p == null
                      ? _locationMessage
                      : _locationCached || stale
                      ? 'Last known location'
                      : 'Current location',
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 4),
                Text(
                  p == null
                      ? 'Enable GPS to see local safety information'
                      : '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Refresh location',
            onPressed: _locating
                ? null
                : () => _loadLastPosition(request: true),
            icon: _locating
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(Icons.refresh, color: _blue),
          ),
        ],
      ),
    );
  }

  Widget _recentIncidentCard(Map<String, dynamic> data) {
    final category = data['category']?.toString() ?? 'Incident';
    final address = data['address']?.toString() ?? '';
    final ts = data['createdAt'];
    final status = (data['status'] ?? 'Pending').toString();
    final color = _categoryColors[category] ?? Colors.redAccent;
    final lat = data['latitude'];
    final lng = data['longitude'];
    final canOpen =
        lat is num &&
        lng is num &&
        lat.isFinite &&
        lng.isFinite &&
        lat.abs() <= 90 &&
        lng.abs() <= 180;
    final distance = _distanceText(data);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: _colors.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: canOpen
              ? () {
                  _open(
                    MapScreen(
                      focusLat: lat.toDouble(),
                      focusLng: lng.toDouble(),
                      focusTitle: category,
                      focusSnippet: (data['description'] ?? address).toString(),
                    ),
                  );
                }
              : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .13),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    _categoryIcons[category] ?? Icons.warning_amber,
                    color: color,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category,
                        style: TextStyle(
                          color: _ink,
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          address,
                          if (ts is Timestamp) _relativeTime(ts),
                        ].where((e) => e.isNotEmpty).join(' • '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 5,
                        children: [
                          _chip(
                            status,
                            status == 'Verified'
                                ? const Color(0xff167047)
                                : status == 'Partially Verified'
                                ? const Color(0xff925000)
                                : _muted,
                          ),
                          if (distance.isNotEmpty) _chip(distance, _blue),
                          if (user != null && data['userId'] == user!.uid)
                            _chip('Your report', _muted),
                        ],
                      ),
                    ],
                  ),
                ),
                if (canOpen) Icon(Icons.chevron_right, color: _muted),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _chip(String text, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
    ),
  );

  Widget _homeBody() => Stack(
    children: [
      ColoredBox(
        color: _surface,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _header(),
                    const SizedBox(height: 14),
                    if (user != null) SosChatBanner(uid: user!.uid),
                    _locationCard(),
                    const SizedBox(height: 14),
                    _safetyCard(),
                    const SizedBox(height: 22),
                    Material(
                      color: const Color(0xffB91C1C),
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _open(const SosScreen()),
                        child: const Padding(
                          padding: EdgeInsets.all(18),
                          child: Row(
                            children: [
                              Icon(Icons.sos, color: Colors.white, size: 32),
                              SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Emergency SOS',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      'Open emergency assistance',
                                      style: TextStyle(
                                        color: Color(0xffFEE2E2),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(Icons.chevron_right, color: Colors.white),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    _section('Quick actions'),
                    const SizedBox(height: 12),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final columns = constraints.maxWidth >= 600
                            ? 3
                            : constraints.maxWidth < 260
                            ? 1
                            : 2;
                        final width =
                            (constraints.maxWidth - (columns - 1) * 12) /
                            columns;
                        return Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.map_outlined,
                                'Live map',
                                'Explore your city',
                                _blue,
                                () => _goToTab(1),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.add_location_alt_outlined,
                                'Report incident',
                                'Share a safety concern',
                                const Color(0xffB45309),
                                () => _goToTab(2),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.local_fire_department_outlined,
                                'Risk heatmap',
                                'Explore risk zones',
                                const Color(0xff7C3AED),
                                () => _open(const HeatmapScreen()),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.shield_outlined,
                                'Safety score',
                                'Search any area',
                                const Color(0xff047857),
                                () => _open(const SafetyScoreScreen()),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.route_outlined,
                                'Safer routes',
                                'Directions on live map',
                                const Color(0xff0369A1),
                                () => _goToTab(1),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: _action(
                                Icons.person_outline,
                                'Profile',
                                'Manage your account',
                                _muted,
                                () => _goToTab(3),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                    _section('Recent incidents'),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => _open(const IncidentHistoryScreen()),
                          child: const Text('View all'),
                        ),
                        TextButton(
                          onPressed: () => _open(const MyReportsScreen()),
                          child: const Text('My reports'),
                        ),
                      ],
                    ),
                    Text(
                      'Latest community reports · not limited to your area',
                      style: TextStyle(color: _muted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    if (user == null)
                      _panel(child: const Text('Sign in to view incidents.'))
                    else if (_reportsError)
                      _panel(
                        child: Column(
                          children: [
                            const Text('Could not load recent incidents.'),
                            TextButton(
                              onPressed: _listenSafety,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else if (_reports == null)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else ...[
                      if (_reportsCached)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Showing cached reports',
                            style: TextStyle(color: _muted),
                          ),
                        ),
                      if (_recent.isEmpty)
                        _panel(
                          child: const Text('No community reports available.'),
                        )
                      else
                        ..._recent.map(_recentIncidentCard),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await SosPushService.signOut();

                          if (!mounted) return;

                          Navigator.pushAndRemoveUntil(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const LoginScreen(),
                            ),
                            (route) => false,
                          );
                        },
                        icon: const Icon(Icons.logout),
                        label: const Text('Sign out'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: Text(
                        'SafeCity · Community-powered safety',
                        style: TextStyle(color: _muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      if (_bannerNotification != null)
        Positioned(
          top: MediaQuery.of(context).padding.top + 8,
          left: 0,
          right: 0,
          child: NotificationBanner(
            notification: _bannerNotification!,
            onView: () {
              setState(() => _bannerNotification = null);
              _open(const NotificationScreen());
            },
            onDismiss: () {
              if (mounted) setState(() => _bannerNotification = null);
            },
          ),
        ),
    ],
  );

  // Tabs are created the first time they are opened, then kept alive.
  final Set<int> _openedTabs = {0};

  void _goToTab(int index) {
    if (index != currentIndex) {
      final event = switch (index) {
        0 => AnalyticsEvent.homeOpened,
        1 => AnalyticsEvent.mapOpened,
        2 => AnalyticsEvent.reportOpened,
        3 => AnalyticsEvent.profileOpened,
        _ => null,
      };

      if (event != null) {
        AnalyticsService.log(event);
      }
    }
    setState(() {
      currentIndex = index;
      _openedTabs.add(index);
    });

    if (index == 0 || index == 1) {
      final p = _lastPosition;
      if (p == null ||
          _locationCached ||
          DateTime.now().difference(p.timestamp) > const Duration(minutes: 1)) {
        unawaited(_loadLastPosition(request: index == 1));
      }
    }
  }

  Widget _buildTabs(Widget homeBody) {
    Widget tab(int i, Widget Function() build) =>
        _openedTabs.contains(i) ? build() : const SizedBox.shrink();

    return PopScope(
      // Android back on Map/Report/Profile -> go to Home tab first.
      canPop: currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && currentIndex != 0) _goToTab(0);
      },
      child: IndexedStack(
        index: currentIndex,
        children: [
          homeBody,
          tab(
            1,
            () => MapScreen(
              dashboardPosition: _lastPosition,
              dashboardLocationFresh:
                  !_locationCached &&
                  _lastPosition != null &&
                  DateTime.now().difference(_lastPosition!.timestamp) <=
                      const Duration(minutes: 5),
              dashboardSafety: _displayAreaSafety,
              dashboardClearanceAvailable: !_votesError && _votes != null,
              dashboardLocating: _locating,
              dashboardLocationMessage: _locationMessage,
              refreshDashboardLocation: () => _loadLastPosition(request: true),
              active: currentIndex == 1,
            ),
          ),
          tab(2, () => const ReportScreen()),
          tab(3, () => const ProfileScreen()),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _displayAreaSafety = _calculateAreaSafety();
    return Scaffold(
      backgroundColor: _surface,
      body: _buildTabs(_homeBody()),
      bottomNavigationBar: PremiumBottomNav(
        currentIndex: currentIndex,
        onTap: _goToTab,
      ),
    );
  }
}
