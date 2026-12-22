import '../services/evaluation_firebase.dart';
import '../services/sample_incident_data.dart';
import '../theme/app_appearance.dart';
// SafeCity UI phase 2
import 'dart:async';
import 'package:geocoding/geocoding.dart';
import 'settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import 'map_screen.dart';
import 'report_screen.dart';
import 'profile_screen.dart';
import 'sos_screen.dart';
import 'notification_screen.dart';
import 'my_reports_screen.dart';
import 'incident_history_screen.dart';
import 'safetyscore_screen.dart';
import 'combined_demo_screen.dart';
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
import '../widgets/pakistan_map_backdrop.dart';
import '../widgets/premium_bottom_nav.dart';
import '../services/sos_push_navigation.dart';
import '../services/analytics_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final User? user = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
  final FirebaseFirestore firestore = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app);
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

  ColorScheme get _colors => Theme.of(context).colorScheme;
  // SafeCity Phase 2 polish
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _blue =>
      _isDark ? const Color(0xffBFDBFE) : const Color(0xff1D4ED8);
  Color get _successInk =>
      _isDark ? const Color(0xff86EFAC) : const Color(0xff166534);
  Color get _warningInk =>
      _isDark ? const Color(0xffFCD34D) : const Color(0xff92400E);

  Widget _homeLink({required VoidCallback? onPressed, required Widget child}) =>
      TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: _blue,
          minimumSize: const Size(48, 48),
        ),
        child: child,
      );
  Color get _muted => _colors.onSurfaceVariant;
  Color get _ink => _colors.onSurface;
  static const _heroNavy = Color(0xff0B1E35);
  static const _heroMuted = Color(0xffB9C9DD);
  static const _heroLink = Color(0xffA5C9FA);

  Widget _heroPanel({required Widget child, bool showMap = false}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: _heroNavy,
      borderRadius: BorderRadius.circular(24),
    ),
    clipBehavior: Clip.antiAlias,
    child: showMap
        ? PakistanMapBackdrop(darkSurface: true, child: child)
        : child,
  );

  Widget _heroAction({
    required VoidCallback onPressed,
    required String label,
  }) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: _heroLink,
      minimumSize: const Size(48, 48),
    ),
    child: Text(label),
  );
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
  bool _refreshingHome = false;
  bool _sosOpen = false;
  int _safetyGeneration = 0;
  Position? _namedPosition;
  String? _areaName;
  DateTime? _nameAttemptAt;
  Position? _nameAttemptPosition;
  bool _namingLocation = false;

  bool _near(Position a, Position b) =>
      Geolocator.distanceBetween(
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      ) <=
      250;

  Future<void> _lookupAreaName(Position p) async {
    if (_namingLocation) return;
    final attempted = _nameAttemptPosition;
    final at = _nameAttemptAt;
    if (attempted != null &&
        at != null &&
        _near(attempted, p) &&
        DateTime.now().difference(at) < const Duration(minutes: 10)) {
      return;
    }
    _nameAttemptPosition = p;
    _nameAttemptAt = DateTime.now();
    _namingLocation = true;
    try {
      final places = await placemarkFromCoordinates(
        p.latitude,
        p.longitude,
      ).timeout(const Duration(seconds: 6));
      if (!mounted || _lastPosition == null || !_near(p, _lastPosition!)) {
        return;
      }
      if (places.isEmpty) return;
      final place = places.first;
      final parts = <String>[];
      for (final value in [
        place.subLocality,
        place.locality,
        place.administrativeArea,
        place.country,
      ]) {
        final name = value?.trim() ?? '';
        if (name.isNotEmpty &&
            !parts.any((x) => x.toLowerCase() == name.toLowerCase())) {
          parts.add(name);
        }
      }
      if (parts.isEmpty) return;
      setState(() {
        _namedPosition = p;
        _areaName = parts.take(3).join(', ');
      });
    } catch (_) {
      // GPS and safety remain available even if geocoding fails.
    } finally {
      _namingLocation = false;
      final latest = _lastPosition;
      if (mounted && latest != null && !_locationCached && !_near(p, latest)) {
        unawaited(_lookupAreaName(latest));
      }
    }
  }

  String? get _currentAreaName {
    final p = _lastPosition;
    final named = _namedPosition;
    return p != null && named != null && _near(p, named) ? _areaName : null;
  }

  Future<void> _refreshHome() async {
    if (_refreshingHome || !mounted) return;
    _refreshingHome = true;
    final reportsReady = Completer<void>();
    try {
      if (user != null) {
        _listenSafety(refresh: reportsReady);
      } else {
        reportsReady.complete();
      }
      await Future.wait<void>([
        _loadLastPosition(request: true),
        reportsReady.future.timeout(
          const Duration(seconds: 12),
          onTimeout: () {},
        ),
      ]);
      if (!mounted) return;
      if (_reportsError ||
          _reportsCached ||
          _reports == null ||
          _votesError ||
          _votes == null ||
          _locationCached ||
          _lastPosition == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Some live data is unavailable. Check the status above and retry if needed.',
            ),
          ),
        );
      }
    } finally {
      _refreshingHome = false;
    }
  }

  void _listenSafety({Completer<void>? refresh}) {
    final generation = ++_safetyGeneration;
    var reportSettled = false;
    var votesSettled = false;
    void finished() {
      if (refresh != null &&
          !refresh.isCompleted &&
          reportSettled &&
          votesSettled) {
        refresh.complete();
      }
    }

    _reportsSub?.cancel();
    _votesSub?.cancel();
    _refreshTimer?.cancel();
    setState(() {
      _reportsCached = true;
      _votes = null;
      _votesError = false;
    });
    _reportsSub = firestore
        .collection(EvaluationFirebase.collectionPath('reports'))
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snapshot) {
            if (!mounted || generation != _safetyGeneration) return;
            final models = <IncidentModel>[];
            final recent = <Map<String, dynamic>>[];
            for (final doc in snapshot.docs) {
              final data = doc.data();
              if ((!EvaluationFirebase.enabled &&
                      !SampleIncidentData.belongsTo(data, sample: false)) ||
                  !SafetyScoreService.isPublicReport(data) ||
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
            if (!snapshot.metadata.isFromCache) {
              reportSettled = true;
              finished();
            }
          },
          onError: (Object error) {
            if (!mounted || generation != _safetyGeneration) return;
            debugPrint('REPORTS ERROR: $error');
            reportSettled = true;
            finished();
            if (mounted) {
              setState(() => _reportsError = true);
            }
          },
        );
    _votesSub = IncidentStatusService.watchVotes().listen(
      (votes) {
        if (!mounted || generation != _safetyGeneration) return;
        setState(() {
          _votes = votes;
          _votesError = false;
        });
        votesSettled = true;
        finished();
      },
      onError: (Object error) {
        if (mounted && generation == _safetyGeneration) {
          setState(() => _votesError = true);
          votesSettled = true;
          finished();
        }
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
        unawaited(_lookupAreaName(position));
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
      color: _colors.surface.withValues(alpha: .76),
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
    color: _colors.surface.withValues(alpha: .76),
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

  Widget _header() => _heroPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const BrandLogo(size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'SafeCity',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Change app theme',
              color: Colors.white,
              onPressed: () => AppAppearance.toggle(context),
              icon: Icon(
                Theme.of(context).brightness == Brightness.dark
                    ? Icons.light_mode_outlined
                    : Icons.dark_mode_outlined,
              ),
            ),
            Theme(
              data: ThemeData.dark(useMaterial3: true).copyWith(
                colorScheme: const ColorScheme.dark(
                  surface: _heroNavy,
                  surfaceContainerHighest: Color(0xff243950),
                  onSurface: Colors.white,
                ),
              ),
              child: NotificationBadge(
                notificationService: notificationService,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(greeting, style: TextStyle(color: _heroMuted, fontSize: 14)),
        StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: _profileStream,
          builder: (context, snap) {
            final name = (snap.data?.data()?['fullName'] ?? '')
                .toString()
                .trim();
            return Text(
              name.isNotEmpty ? name : (user?.email ?? 'SafeCity User'),
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Text(currentDate(), style: TextStyle(color: _heroMuted, fontSize: 12)),
      ],
    ),
  );

  late final Stream<DocumentSnapshot<Map<String, dynamic>>>? _profileStream =
      user == null
      ? null
      : firestore.collection(EvaluationFirebase.collectionPath('users')).doc(user!.uid).snapshots();

  Widget _safetyCard() {
    final result = _displayAreaSafety;
    final provisional = _votesError || _votes == null;
    final color = result == null
        ? _heroMuted
        : provisional
        ? const Color(0xffFCD34D)
        : switch (result.level) {
            SafetyLevel.safe => const Color(0xff34D6A2),
            SafetyLevel.moderate => const Color(0xffFCD34D),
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
    return _heroPanel(
      showMap: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_outlined, color: _heroLink),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Area Safety Score',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '1 km radius · Report-based estimate',
            style: TextStyle(color: _heroMuted, fontSize: 12),
          ),
          const SizedBox(height: 16),
          if (result != null) ...[
            Row(
              children: [
                Semantics(
                  label: 'Safety score ${result.score} out of 100',
                  excludeSemantics: true,
                  child: SizedBox(
                    width: 100,
                    height: 100,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        CircularProgressIndicator(
                          value: result.score / 100,
                          strokeWidth: 7,
                          backgroundColor: Colors.white24,
                          color: color,
                        ),
                        Center(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${result.score}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const Text(
                                    '/ 100',
                                    style: TextStyle(color: _heroMuted),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        provisional ? 'Estimated score' : result.label,
                        style: TextStyle(
                          color: color,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${result.incidentCount} distinct incidents counted in score',
                        style: const TextStyle(color: _heroMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (provisional)
              Text(
                'Clearance status unavailable. Provisional estimate.',
                style: TextStyle(color: color, fontSize: 12),
              ),
          ] else ...[
            Text(
              'Not available',
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 18,
              ),
            ),
            Text(message, style: TextStyle(color: _heroMuted)),
          ],
          const SizedBox(height: 4),
          Text(
            'Based on available reports, not a guarantee of safety.',
            style: TextStyle(color: _heroMuted, fontSize: 12),
          ),
          Wrap(
            spacing: 8,
            children: [
              _heroAction(onPressed: () => _goToTab(1), label: 'Live map'),
              _heroAction(
                onPressed: () => _open(const SafetyScoreScreen()),
                label: 'Safety details',
              ),
              if (_reportsError || _votesError)
                _heroAction(onPressed: _refreshHome, label: 'Retry'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emergencyCard() => Material(
    color: const Color(0xffB91C1C),
    borderRadius: BorderRadius.circular(22),
    child: InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: () => unawaited(_openSos()),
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
                    style: TextStyle(color: Color(0xffFECACA)),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: Colors.white),
          ],
        ),
      ),
    ),
  );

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
                      : _currentAreaName ??
                            '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}',
                  style: TextStyle(color: _muted, fontSize: 12),
                ),
                if (p != null && _currentAreaName != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    '${p.latitude.toStringAsFixed(4)}, ${p.longitude.toStringAsFixed(4)}',
                    style: TextStyle(color: _muted, fontSize: 11),
                  ),
                ],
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
    final baseColor = _categoryColors[category] ?? Colors.redAccent;
    final color = _isDark
        ? Color.lerp(baseColor, Colors.white, .50)!
        : baseColor;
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
        color: _colors.surface.withValues(alpha: .76),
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
                                ? _successInk
                                : status == 'Partially Verified'
                                ? _warningInk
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
      PakistanMapBackdrop(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: _refreshHome,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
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
                      if (SampleIncidentData.combinedPreviewEnabled &&
                          !EvaluationFirebase.enabled && user != null) ...[
                        const SizedBox(height: 14),
                        const CombinedDemoPanel(compact: true),
                      ],
                      const SizedBox(height: 14),
                      _emergencyCard(),
                      const SizedBox(height: 18),
                      _section('Quick actions'),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final columns =
                              constraints.maxWidth < 300 ||
                                  MediaQuery.textScalerOf(context).scale(14) >
                                      18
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
                                  _warningInk,
                                  () => _goToTab(2),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      _panel(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            _homeLink(
                              onPressed: () => _requestMapLayer(true),
                              child: const Text('Risk heatmap'),
                            ),
                            _homeLink(
                              onPressed: () => _requestMapLayer(false),
                              child: const Text('Safe routes'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      _section('Recent incidents'),
                      Wrap(
                        spacing: 8,
                        children: [
                          _homeLink(
                            onPressed: () =>
                                _open(const IncidentHistoryScreen()),
                            child: const Text('View all'),
                          ),
                          _homeLink(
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
                              _homeLink(
                                onPressed: _refreshHome,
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
                            child: const Text(
                              'No community reports available.',
                            ),
                          )
                        else
                          ..._recent.map(_recentIncidentCard),
                      ],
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
  int _mapLayerSerial = 0;
  int _mapLayerRequest = 0;

  void _requestMapLayer(bool heatmap) {
    setState(() {
      _mapLayerSerial++;
      _mapLayerRequest = heatmap ? _mapLayerSerial : -_mapLayerSerial;
    });
    _goToTab(1);
  }

  Future<void> _openSos() async {
    if (_sosOpen || !mounted) return;
    _sosOpen = true;
    try {
      await Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const SosScreen()));
    } finally {
      _sosOpen = false;
    }
  }

  void _goToTab(int index) {
    if (index == 3) {
      unawaited(_openSos());
      return;
    }
    if (index != currentIndex) {
      final event = switch (index) {
        0 => AnalyticsEvent.homeOpened,
        1 => AnalyticsEvent.mapOpened,
        2 => AnalyticsEvent.reportOpened,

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

  Widget _moreBody() => SafeArea(
    child: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'More',
          style: Theme.of(
            context,
          ).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          'Account, appearance and safety tools',
          style: TextStyle(color: _muted),
        ),
        const SizedBox(height: 16),
        _panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _moreLink('Profile', Icons.person_outline, const ProfileScreen()),
              _moreLink(
                'Settings & appearance',
                Icons.settings_outlined,
                const SettingsScreen(),
              ),
              _moreLink(
                'Notifications',
                Icons.notifications_outlined,
                const NotificationScreen(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _panel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.layers_outlined, color: _blue),
                title: const Text('Risk heatmap'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _requestMapLayer(true),
              ),
              _moreLink(
                'Safety score details',
                Icons.shield_outlined,
                const SafetyScoreScreen(),
              ),
              if (SampleIncidentData.combinedPreviewEnabled &&
                  !EvaluationFirebase.enabled && user != null)
                _moreLink(
                  'Combined demo · real + sample',
                  Icons.science_outlined,
                  const CombinedDemoScreen(),
                ),
              _moreLink(
                'Incident history',
                Icons.history,
                const IncidentHistoryScreen(),
              ),
              _moreLink(
                'My reports',
                Icons.description_outlined,
                const MyReportsScreen(),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _moreLink(String label, IconData icon, Widget screen) => ListTile(
    leading: Icon(icon, color: _blue),
    title: Text(label),
    trailing: const Icon(Icons.chevron_right),
    onTap: () {
      if (screen is ProfileScreen) {
        AnalyticsService.log(AnalyticsEvent.profileOpened);
      }
      _open(screen);
    },
  );

  Widget _buildTabs(Widget homeBody) {
    Widget tab(int i, Widget Function() build) =>
        _openedTabs.contains(i) ? build() : const SizedBox.shrink();

    return PopScope(
      // Android back on Map/Report/More -> go to Home tab first.
      canPop: currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && currentIndex != 0) _goToTab(0);
      },
      child: IndexedStack(
        index: currentIndex,
        children: [
          TickerMode(enabled: currentIndex == 0, child: homeBody),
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
              heatmapRequest: _mapLayerRequest,
            ),
          ),
          TickerMode(
            enabled: currentIndex == 2,
            child: tab(2, () => const ReportScreen()),
          ),
          const SizedBox.shrink(), // SOS opens a dedicated route.
          TickerMode(
            enabled: currentIndex == 4,
            child: tab(4, () => PakistanMapBackdrop(child: _moreBody())),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _displayAreaSafety = _calculateAreaSafety();
    // Phase 45 polish: adaptive status bar for Home and More.
    // Child AppBars on Map/Report supply their own system overlay style.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (_isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(statusBarColor: Colors.transparent),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: _buildTabs(_homeBody()),
        bottomNavigationBar: PremiumBottomNav(
          currentIndex: currentIndex,
          onTap: _goToTab,
        ),
      ),
    );
  }
}
