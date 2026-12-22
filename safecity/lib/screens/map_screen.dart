import '../services/evaluation_firebase.dart';
import '../services/sample_incident_data.dart';
import '../services/report_evidence_source.dart';
import '../theme/app_appearance.dart';
import '../services/performance_service.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';

import '../services/places_service.dart';
import '../services/directions_service.dart';
import '../widgets/legend_drawer.dart';
import '../widgets/geoapify_attribution.dart';
import '../widgets/emergency_sos_sheet.dart';
import '../widgets/safety_score_card.dart';
import '../models/incident_model.dart';
import '../services/safety_score_service.dart';
import '../services/heatmap_zone_service.dart';
import '../widgets/safety_map_search.dart';
import '../services/phone_service.dart';
import '../services/share_service.dart';
import '../services/incident_status_service.dart';
import '../services/route_guard.dart';
import '../services/route_test_service.dart';
import '../services/route_demo_policy.dart';
import '../services/route_demo_access.dart';
import 'sos_screen.dart';
import '../services/analytics_service.dart';
import 'package:flutter/foundation.dart' show Factory, kDebugMode, setEquals;
import 'package:flutter/gestures.dart'
    show EagerGestureRecognizer, OneSequenceGestureRecognizer;

/// One alternative route returned by the Directions API, with its safety
/// score (M5 — Safe Route Suggestion).
class _RouteOption {
  final List<LatLng> points;
  final String distanceText;
  final String durationText;
  final int durationSeconds;
  final String summary;
  RouteSafetyResult safety;

  _RouteOption({
    required this.points,
    required this.distanceText,
    required this.durationText,
    required this.durationSeconds,
    required this.summary,
    required this.safety,
  });
}

class MapScreen extends StatefulWidget {
  final double? focusLat;
  final double? focusLng;
  final String? focusTitle;
  final String? focusSnippet;

  /// true -> draw the route to the focus point straight away (used by the
  /// SOS screen's "Directions" buttons).
  final bool routeToFocus;
  // When embedded in Home, use the exact same current-area snapshot.
  // Standalone incident/SOS maps keep their own GPS and reports.
  final Position? dashboardPosition;
  final bool dashboardLocationFresh;
  final SafetyResult? dashboardSafety;
  final bool dashboardClearanceAvailable;
  final bool dashboardLocating;
  final String dashboardLocationMessage;
  final Future<void> Function()? refreshDashboardLocation;
  final bool active;
  final bool samplePreview;

  /// A positive request opens Heatmap; a negative request opens live routes.
  final int heatmapRequest;

  const MapScreen({
    super.key,
    this.focusLat,
    this.focusLng,
    this.focusTitle,
    this.focusSnippet,
    this.routeToFocus = false,
    this.dashboardPosition,
    this.dashboardLocationFresh = false,
    this.dashboardSafety,
    this.dashboardClearanceAvailable = false,
    this.dashboardLocating = false,
    this.dashboardLocationMessage = 'Location unavailable',
    this.refreshDashboardLocation,
    this.active = true,
    this.samplePreview = false,
    this.heatmapRequest = 0,
  });

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  GoogleMapController? mapController;

  final PlacesService placesService = PlacesService();
  final DirectionsService directionsService = DirectionsService();

  StreamSubscription<ReportEvidenceBatch>? _incidentSub;
  StreamSubscription<Position>? _navigationSub;

  Position? currentPosition;

  List<ReportDoc> incidentDocs = [];
  String selectedFilter = "All";

  Set<Marker> incidentMarkers = {};
  Set<Marker> placeMarkers = {};
  Marker? meMarker;
  Marker? searchedMarker;
  Marker? focusedMarker;
  Set<Marker> markers = {};

  Set<Polyline> polylines = {};
  String distanceText = "";
  String durationText = "";
  LatLng? destinationLatLng;
  bool isNavigating = false;

  // Navigation mode: every other button is hidden; only "End Navigation"
  // stays. Ending it brings the map back to how it was before the route.
  CameraPosition? _lastCamera; // updated while the map moves
  CameraPosition? _cameraBeforeRoute; // restored after End Navigation

  final TextEditingController searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String? _searchError;
  bool _locating = false;
  bool get _usesDashboard => widget.refreshDashboardLocation != null;
  Timer? _gpsRefreshTimer;
  bool _locationPermissionRequested = false;
  int _placeMarkerGeneration = 0;
  Position? _nearbyOrigin;
  DateTime? _nearbyLoadedAt;
  bool _locationFresh = false;
  bool _sheetOpen = false;
  bool _routeLoading = false;
  int _markerGeneration = 0;
  int _placeRequest = 0;
  int _routeRequest = 0;
  int _navigationGeneration = 0;
  bool _showEmergencyPlaces = true;
  bool _heatmapMode = false;
  bool _heatmapRetrying = false;
  Timer? _heatmapTimer;
  String _heatCategory = 'All';
  int _heatDays = 90;
  double? _heatRadius;
  LatLng? _heatAnchor;
  String _heatAnchorName = 'All reported areas';
  bool _heatMajorOnly = false;
  HeatmapZones _heatZones = const HeatmapZones([], 0, 0);
  bool get _canChangeLayer =>
      !isNavigating &&
      !_routeLoading &&
      routeOptions.isEmpty &&
      !_sheetOpen &&
      !_heatmapRetrying;
  bool get _showHeatmap =>
      _heatmapMode && !isNavigating && routeOptions.isEmpty && !_routeLoading;

  bool get _darkMap => Theme.of(context).brightness == Brightness.dark;
  bool get _searchActive =>
      _searchFocus.hasFocus || searchController.text.trim().isNotEmpty;

  List<dynamic> searchResults = [];
  bool searching = false;

  bool placesLoaded = false;
  bool _loadingPlaces = false;
  List<dynamic> policePlaces = [];
  List<dynamic> hospitalPlaces = [];
  List<dynamic> firePlaces = [];

  double currentZoom = 14;

  // Live traffic layer (Google Maps SDK — free, no extra API).
  bool showTraffic = false;

  // ---- M4 Safety Score / M5 Safe Route ----
  List<IncidentModel> incidents = [];
  SafetyResult? areaSafety;
  List<_RouteOption> routeOptions = [];
  int selectedRouteIndex = 0;

  // ---- Live Route Guard / incident status / Route Test ----
  // (committee: react at run time when an incident happens on the route,
  //  let the user change route, show cleared places as safe again, and
  //  test everything with fake scenarios)
  List<IncidentModel> _rawIncidents = [];
  Map<String, IncidentVotes> _votes = {};
  Set<String> _clearedIds = {}; // cleared by people's answers
  StreamSubscription<Map<String, IncidentVotes>?>? _votesSub;
  RouteHazard? _hazard;
  final Set<String> _ignoredHazards = {};
  bool _rerouting = false;
  bool _findingAlternative = false;
  List<_RouteOption> _proposalOptions = [];
  int _previewIndex = 0;
  bool _reviewPending = false;
  final Map<String, DateTime> _hazardSearchAttempts = {};
  bool _confirmingRisk = false;
  _RouteOption? get _proposedRoute =>
      _previewIndex >= 0 && _previewIndex < _proposalOptions.length
      ? _proposalOptions[_previewIndex]
      : null;
  Position? _proposalOrigin;
  DateTime? _proposalAt;
  String? _proposalHazardId;
  String? _proposalMessage;
  int _proposalGeneration = 0;
  final List<IncidentModel> _localTestIncidents = [];
  DateTime _lastGuardCheck = DateTime(2000);
  DateTime _lastAutoReroute = DateTime(2000);
  bool testMode = false;

  bool get _allowRouteTests => !widget.samplePreview && RouteDemoAccess.enabled;
  static const _sampleOrigin =
      LatLng(SampleIncidentData.latitude, SampleIncidentData.longitude);

  bool _reportsReady = false;
  bool _clearanceAvailable = false;

  static const Color _mapNavy = Color(0xff081B35);
  static const Color _mapBlue = Color(0xff2563EB);
  ColorScheme get _mapColors => Theme.of(context).colorScheme;
  Color get _mapActionInk =>
      _darkMap ? const Color(0xffBFDBFE) : const Color(0xff1D4ED8);
  Color get _mapMuted => _mapColors.onSurfaceVariant;
  Color get _mapInk => _mapColors.onSurface;
  Color get _mapSurface => _mapColors.surface;
  String _testCategory = "Fire";
  Timer? _simTimer;
  double _simMeters = 0;
  bool get _simulating => _simTimer != null;
  static const double _simSpeedMps = 11; // ~40 km/h

  // ---- Legend highlight (tap an item in the ≡ legend) ----
  static const List<String> _incidentTypes = [
    "Accident",
    "Fire",
    "Harassment",
    "Road Damage",
    "Fight",
  ];
  String? _highlight;
  List<LatLng> _highlightPoints = [];
  Color _highlightColor = Colors.redAccent;
  Set<Circle> _highlightCircles = {};

  BitmapDescriptor? policeIcon;
  BitmapDescriptor? hospitalIcon;
  BitmapDescriptor? fireIcon;

  final Map<String, BitmapDescriptor> _incidentIconCache = {};
  final Map<String, BitmapDescriptor> _clusterIconCache = {};

  static const CameraPosition initialCamera = CameraPosition(
    target: LatLng(33.6844, 73.0479),
    zoom: 14,
  );

  @override
  void initState() {
    super.initState();
    RouteDemoAccess.state.addListener(_onDemoAccessChanged);
    _heatmapMode = widget.heatmapRequest > 0;
    if (_heatmapMode) {
      AnalyticsService.log(AnalyticsEvent.heatmapViewed);
      _startHeatmapTimer();
    }
    _searchFocus.addListener(_onSearchFocusChanged);
    _loadCustomIcons();
    unawaited(_loadNightMapStyle());
    _listenIncidents();
    if (widget.samplePreview) {
      // Sample origin is fixed; never substitute it for GPS.
    } else if (_usesDashboard) {
      _syncDashboardPosition();
    } else {
      unawaited(getCurrentLocation());
      _gpsRefreshTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted && widget.active && !isNavigating) {
          unawaited(getCurrentLocation());
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant MapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.heatmapRequest != widget.heatmapRequest &&
        widget.heatmapRequest != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.active) _setHeatmap(widget.heatmapRequest > 0);
      });
    }
    if (_usesDashboard &&
        !isNavigating &&
        (oldWidget.dashboardPosition != widget.dashboardPosition ||
            oldWidget.dashboardLocationFresh != widget.dashboardLocationFresh ||
            oldWidget.active != widget.active)) {
      _syncDashboardPosition();
    }
  }

  void _syncDashboardPosition() {
    if (!_usesDashboard || isNavigating) return;
    final p = widget.dashboardPosition;
    if (p == null) {
      currentPosition = null;
      _locationFresh = false;
      meMarker = null;
      _rebuildAllMarkers();
      return;
    }
    final first = currentPosition == null;
    _setMapPosition(p, fresh: widget.dashboardLocationFresh, recenter: first);
    if (widget.active && widget.dashboardLocationFresh) {
      unawaited(loadNearbyPlaces());
    }
  }

  static const String _lightMapStyle =
      '[{"featureType":"poi","stylers":[{"visibility":"off"}]},{"featureType":"transit","stylers":[{"visibility":"off"}]},{"featureType":"road","elementType":"geometry","stylers":[{"saturation":-35}]},{"featureType":"water","elementType":"geometry","stylers":[{"color":"#B9DDF3"}]},{"featureType":"landscape","elementType":"geometry","stylers":[{"color":"#F1F4F8"}]}]';
  String? _nightMapStyle;

  Future<void> _loadNightMapStyle() async {
    try {
      final style = await rootBundle.loadString(
        'assets/map_styles/night_style.json',
      );
      if (mounted) setState(() => _nightMapStyle = style);
    } catch (_) {
      // Optional bundled style; the map remains usable.
    }
  }

  void _toggleMapStyle() {
    unawaited(AppAppearance.toggle(context));
  }

  @override
  void dispose() {
    RouteDemoAccess.state.removeListener(_onDemoAccessChanged);
    _heatmapTimer?.cancel();
    _gpsRefreshTimer?.cancel();
    _searchDebounce?.cancel();
    _searchFocus.removeListener(_onSearchFocusChanged);
    _searchFocus.dispose();
    searchController.dispose();
    _incidentSub?.cancel();
    _navigationSub?.cancel();
    _votesSub?.cancel();
    _simTimer?.cancel();
    super.dispose();
  }

  // ===============================
  // Custom marker icons (Police / Hospital / Fire)
  // ===============================
  Future<void> _loadCustomIcons() async {
    policeIcon = await _safeLoadIcon(
      "assets/icons/police.png",
      BitmapDescriptor.hueBlue,
    );
    hospitalIcon = await _safeLoadIcon(
      "assets/icons/hospital.png",
      BitmapDescriptor.hueGreen,
    );
    fireIcon = await _safeLoadIcon(
      "assets/icons/firestation.png",
      BitmapDescriptor.hueOrange,
    );
    if (mounted) _rebuildPlaceMarkers();
  }

  Future<BitmapDescriptor> _safeLoadIcon(
    String path,
    double fallbackHue,
  ) async {
    try {
      return await BitmapDescriptor.asset(
        const ImageConfiguration(size: Size(40, 40)),
        path,
      );
    } catch (e) {
      debugPrint("custom icon load failed ($path): $e");
      return BitmapDescriptor.defaultMarkerWithHue(fallbackHue);
    }
  }

  // ===============================
  // Incident category icon (cached)
  // ===============================
  Future<BitmapDescriptor> getIncidentIcon(String category) async {
    if (_incidentIconCache.containsKey(category)) {
      return _incidentIconCache[category]!;
    }

    String? assetPath;
    switch (category) {
      case "Accident":
        assetPath = "assets/icons/accident.png";
        break;
      case "Fire":
        assetPath = "assets/icons/fire.png";
        break;
      case "Harassment":
        assetPath = "assets/icons/harassment.png";
        break;
      case "Road Damage":
        assetPath = "assets/icons/road_damage.png";
        break;
      case "Fight":
        assetPath = "assets/icons/fight.png";
        break;
    }

    if (assetPath == null) {
      _incidentIconCache[category] = BitmapDescriptor.defaultMarker;
      return BitmapDescriptor.defaultMarker;
    }

    try {
      final icon = await BitmapDescriptor.asset(
        const ImageConfiguration(size: Size(34, 34)),
        assetPath,
      );
      _incidentIconCache[category] = icon;
      return icon;
    } catch (e) {
      debugPrint("incident icon error ($category): $e");
      _incidentIconCache[category] = BitmapDescriptor.defaultMarker;
      return BitmapDescriptor.defaultMarker;
    }
  }

  // ===============================
  // Realtime Firestore incidents
  // ===============================
  void _listenIncidents() {
    _incidentSub = ReportEvidenceSource.watch(combinedPreview: widget.samplePreview)
        .listen(
          (batch) {
            if (!mounted) return;

            _reportsReady = batch.confirmed;

            final docs = batch.docs.where((doc) {
              final data = doc.data();

              if (data['isTest'] == true) {
                return false;
              }

              if (!SafetyScoreService.isPublicReport(data)) {
                return false;
              }

              final lat = data['latitude'];
              final lng = data['longitude'];

              return lat is num &&
                  lng is num &&
                  lat.isFinite &&
                  lng.isFinite &&
                  lat.abs() <= 90 &&
                  lng.abs() <= 180;
            }).toList();

            incidentDocs = docs;
            final models = <IncidentModel>[];
            for (final doc in docs) {
              try {
                final model = ReportEvidenceSource.modelFor(doc, combinedPreview: widget.samplePreview);
                if (model != null &&
                    model.latitude.isFinite &&
                    model.longitude.isFinite &&
                    model.latitude.abs() <= 90 &&
                    model.longitude.abs() <= 180) {
                  models.add(model);
                }
              } catch (_) {
                // Skip malformed legacy reports, as on Home.
              }
            }
            _rawIncidents = models;

            _applyIncidentStatus();
          },
          onError: (Object error) {
            debugPrint("incident stream error: $error");

            if (!mounted) return;

            setState(() {
              _reportsReady = false;
              if (widget.samplePreview) {
                incidentDocs = [];
                _rawIncidents = [];
              }
              _resetProposal();
              areaSafety = null;
            });
            if (widget.samplePreview) {
              _applyIncidentStatus();
            } else {
              _rescoreRoutes();
            }
          },
        );

    _votesSub = IncidentStatusService.watchConfirmedVotes(samplePreview: widget.samplePreview).listen(
      (votes) {
        if (!mounted) return;

        _votes = votes ?? {};
        _clearanceAvailable = votes != null;

        _applyIncidentStatus();
      },
      onError: (Object error) {
        debugPrint("incident clearance unavailable: $error");

        if (!mounted) return;

        _votes = {};
        _clearanceAvailable = false;

        _applyIncidentStatus();
      },
    );
  }

  /// Raw reports + answers -> incidents with active / cleared status.
  void _applyIncidentStatus() {
    final evidence = <IncidentModel>[
      ..._rawIncidents,
      if (_allowRouteTests) ..._localTestIncidents,
    ];
    // Match the combined dashboard/heatmap conservative provisional score.
    incidents = widget.samplePreview && !_clearanceAvailable
        ? evidence
        : IncidentStatusService.applyStatus(evidence, _votes);
    _clearedIds = {
      for (final i in _rawIncidents)
        if (_clearanceAvailable &&
            IncidentStatusService.clearedByVotes(i, _votes[i.id]))
          i.id,
    };
    _rebuildIncidentMarkers();
    _recomputeAreaSafety();
    _rescoreRoutes();
    _checkRouteHazard(force: true);
    if (_heatmapMode) _refreshHeatmap();
  }

  // ===============================
  // Simple grid-based clustering for incidents
  // ===============================
  double _gridCellSizeForZoom(double zoom) {
    if (zoom >= 17) return 0.0006;
    if (zoom >= 15) return 0.003;
    if (zoom >= 13) return 0.012;
    return 0.05;
  }

  Future<void> _rebuildIncidentMarkers() async {
    final generation = ++_markerGeneration;

    final finishMarkers = PerformanceService.begin(
      PerformanceOperation.mapLoading,
    );

    try {
      final filtered = <Map<String, dynamic>>[];

      for (var doc in incidentDocs) {
        final data = doc.data();
        if (data["latitude"] == null || data["longitude"] == null) continue;
        // AIVE: Suspicious reports (and removed categories) are not shown.
        if (!SafetyScoreService.isPublicReport(data)) continue;
        if (selectedFilter != "All" && data["category"] != selectedFilter) {
          continue;
        }
        filtered.add({
          ...data,
          "_docId": ReportEvidenceSource.idFor(doc, combinedPreview: widget.samplePreview),
        });
      }

      final cellSize = _gridCellSizeForZoom(currentZoom);
      final Map<String, List<Map<String, dynamic>>> buckets = {};

      for (var data in filtered) {
        final lat = (data["latitude"] as num).toDouble();
        final lng = (data["longitude"] as num).toDouble();
        final cellX = (lng / cellSize).floor();
        final cellY = (lat / cellSize).floor();
        final key = "$cellX:$cellY";
        buckets.putIfAbsent(key, () => []).add(data);
      }

      final Set<Marker> newMarkers = {};

      for (var entry in buckets.entries) {
        final group = entry.value;

        if (group.length == 1) {
          final data = group.first;
          final lat = (data["latitude"] as num).toDouble();
          final lng = (data["longitude"] as num).toDouble();
          // Cleared by people's answers -> green "safe again" marker.
          final cleared = _clearedIds.contains(data["_docId"]);
          final synthetic = widget.samplePreview && SampleIncidentData.isSample(data);
          final title = '${widget.samplePreview ? (synthetic ? "SAMPLE · " : "REAL · ") : ""}${data["category"] ?? "Incident"}';
          final icon = synthetic
              ? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet)
              : cleared
              ? BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueGreen)
              : await getIncidentIcon(data["category"] ?? "");

          newMarkers.add(
            Marker(
              markerId: MarkerId("incident_${data['_docId']}"),
              consumeTapEvents: true,
              position: LatLng(lat, lng),
              icon: icon,
              alpha: cleared ? 0.85 : 1.0,
              infoWindow: InfoWindow(
                title: cleared ? 'Cleared: $title' : title,
                snippet: data["description"],
              ),
              onTap: () => _showLocationSheet(
                LatLng(lat, lng),
                title,
                (data["description"] ?? data["address"] ?? "").toString(),
              ),
            ),
          );
        } else {
          double avgLat = 0;
          double avgLng = 0;
          for (var data in group) {
            avgLat += (data["latitude"] as num).toDouble();
            avgLng += (data["longitude"] as num).toDouble();
          }
          avgLat /= group.length;
          avgLng /= group.length;

          final clusterTarget = LatLng(avgLat, avgLng);
          final clusterIcon = await _createClusterIcon(group.length);

          newMarkers.add(
            Marker(
              markerId: MarkerId("cluster_${entry.key}"),
              anchor: const Offset(0.5, 0.5),
              consumeTapEvents: true,
              position: clusterTarget,
              icon: clusterIcon,
              onTap: () {
                if (currentZoom >= 19) {
                  _showLocationSheet(
                    clusterTarget,
                    '${group.length} incident reports',
                    group
                        .map(
                          (item) =>
                              '${widget.samplePreview && SampleIncidentData.isSample(item) ? "SAMPLE · " : ""}${item["category"] ?? "Incident"}: ${item["description"] ?? ""}',
                        )
                        .join('\n'),
                  );
                } else {
                  moveCamera(clusterTarget, math.min(currentZoom + 2, 20.0));
                }
              },
            ),
          );
        }
      }

      if (!mounted || generation != _markerGeneration) return;
      incidentMarkers = newMarkers;
      _rebuildAllMarkers();
    } finally {
      finishMarkers();
    }
  }

  Future<BitmapDescriptor> _createClusterIcon(
    int count, {
    Color color = const Color(0xffC2413B),
  }) async {
    final cacheKey = '${color.toARGB32()}:${count > 99 ? 100 : count}';

    if (_clusterIconCache.containsKey(cacheKey)) {
      return _clusterIconCache[cacheKey]!;
    }

    const double size = 96;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, size, size));

    final fillPaint = Paint()..color = color;
    canvas.drawCircle(const Offset(size / 2, size / 2), size / 2, fillPaint);

    final borderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(
      const Offset(size / 2, size / 2),
      size / 2 - 3,
      borderPaint,
    );

    final label = count > 99 ? "99+" : count.toString();
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: count > 99 ? 30 : 38,
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    textPainter.layout();
    textPainter.paint(
      canvas,
      Offset((size - textPainter.width) / 2, (size - textPainter.height) / 2),
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(size.toInt(), size.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );

    image.dispose();
    picture.dispose();
    final descriptor = BitmapDescriptor.bytes(bytes, width: 34, height: 34);
    _clusterIconCache[cacheKey] = descriptor;
    return descriptor;
  }

  // ===============================
  // Marker set assembly
  // ===============================
  void _rebuildAllMarkers() {
    final combined = <Marker>{};
    combined.addAll(incidentMarkers);
    combined.addAll(placeMarkers);
    if (_allowRouteTests) {
      for (final i in _localTestIncidents) {
        combined.add(
          Marker(
            markerId: MarkerId(i.id),
            position: LatLng(i.latitude, i.longitude),
            icon: BitmapDescriptor.defaultMarkerWithHue(
              BitmapDescriptor.hueOrange,
            ),
            infoWindow: InfoWindow(title: 'TEST ${i.category} (local only)'),
          ),
        );
      }
    }
    if (meMarker != null) combined.add(meMarker!);
    if (searchedMarker != null) combined.add(searchedMarker!);
    if (focusedMarker != null) combined.add(focusedMarker!);

    if (!mounted || setEquals(markers, combined)) return;
    setState(() {
      markers = combined;
    });
  }

  // ===============================
  // Camera helper
  // ===============================
  void moveCamera(LatLng target, double zoom) {
    if (mapController == null) return;
    mapController!.animateCamera(CameraUpdate.newLatLngZoom(target, zoom));
  }

  // ===============================
  // getCurrentLocation
  // ===============================
  Future<void> getCurrentLocation({bool userInitiated = false}) async {
    if (widget.samplePreview) {
      if (mounted && !_showHeatmap) moveCamera(_sampleOrigin, 15);
      return;
    }
    if (!mounted || _locating || isNavigating) return;
    if (_usesDashboard) {
      if (widget.dashboardLocating) return;
      setState(() => _locating = true);
      try {
        await widget.refreshDashboardLocation!();
        if (mounted && userInitiated) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !widget.active || _showHeatmap) return;
            final p = widget.dashboardPosition;
            if (p != null && widget.dashboardLocationFresh) {
              moveCamera(LatLng(p.latitude, p.longitude), 16);
            } else {
              _mapSnack(widget.dashboardLocationMessage);
            }
          });
        }
      } finally {
        if (mounted) setState(() => _locating = false);
      }
      return;
    }
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (!mounted) return;
        _clearMapLocation();
        if (mounted && userInitiated) {
          _mapSnack('Turn on device location and retry.');
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied &&
          (!_locationPermissionRequested || userInitiated)) {
        _locationPermissionRequested = true;
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (!mounted) return;
        _clearMapLocation();
        if (mounted && userInitiated) {
          _mapSnack('Allow SafeCity location access in Settings.');
        }
        return;
      }
      if (currentPosition == null) {
        try {
          final cached = await Geolocator.getLastKnownPosition();
          if (cached != null && mounted) {
            _setMapPosition(cached, fresh: false);
          }
        } catch (_) {}
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      _setMapPosition(
        position,
        fresh: true,
        recenter: userInitiated || currentPosition == null,
      );
      unawaited(loadNearbyPlaces());
    } catch (e) {
      if (mounted) {
        final p = currentPosition;
        if (p == null ||
            DateTime.now().difference(p.timestamp) >
                const Duration(minutes: 5)) {
          _locationFresh = false;
        }
        _recomputeAreaSafety();
      }
      debugPrint('MAP GPS ERROR: ${e.runtimeType}');
      if (mounted && userInitiated) {
        _mapSnack('Could not get a fresh GPS fix. Retry outdoors.');
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _clearMapLocation() {
    currentPosition = null;
    _locationFresh = false;
    meMarker = null;
    _rebuildAllMarkers();
    _recomputeAreaSafety();
  }

  void _setMapPosition(
    Position position, {
    required bool fresh,
    bool recenter = true,
  }) {
    currentPosition = position;
    _locationFresh = fresh;
    final target = LatLng(position.latitude, position.longitude);
    meMarker = Marker(
      markerId: const MarkerId('me'),
      position: target,
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      infoWindow: InfoWindow(
        title: fresh ? 'You are here' : 'Last known location',
      ),
    );
    _rebuildAllMarkers();
    _recomputeAreaSafety();
    if (recenter &&
        !_showHeatmap &&
        widget.focusLat == null &&
        routeOptions.isEmpty &&
        !_searchActive &&
        searchedMarker == null) {
      moveCamera(target, 16);
    }
  }

  // ===============================
  // Nearby Places (zoom-gated visibility)
  // ===============================
  Future<void> loadNearbyPlaces() async {
    final origin = currentPosition;
    if (origin == null || !_locationFresh || _loadingPlaces) return;
    final previous = _nearbyOrigin;
    final loadedAt = _nearbyLoadedAt;
    if (placesLoaded &&
        previous != null &&
        loadedAt != null &&
        Geolocator.distanceBetween(
              previous.latitude,
              previous.longitude,
              origin.latitude,
              origin.longitude,
            ) <
            1500 &&
        DateTime.now().difference(loadedAt) < const Duration(minutes: 10)) {
      return;
    }
    _loadingPlaces = true;
    try {
      var completed = 0;
      final groups = <List<dynamic>>[];
      for (final type in ['police', 'hospital', 'fire_station']) {
        if (!mounted) return;
        try {
          final group = await placesService
              .nearbyPlaces(
                latitude: origin.latitude,
                longitude: origin.longitude,
                type: type,
              )
              .timeout(const Duration(seconds: 40));
          groups.add(group);
          completed++;
        } catch (e) {
          debugPrint('Nearby $type error: ${e.runtimeType}');
          groups.add([]);
        }
      }
      if (!mounted) return;
      final latest = currentPosition;
      if (latest == null ||
          Geolocator.distanceBetween(
                latest.latitude,
                latest.longitude,
                origin.latitude,
                origin.longitude,
              ) >=
              1500) {
        return;
      }
      policePlaces = groups[0];
      hospitalPlaces = groups[1];
      firePlaces = groups[2];
      placesLoaded = completed == 3;
      _nearbyOrigin = origin;
      _nearbyLoadedAt = DateTime.now();
      await _rebuildPlaceMarkers();
    } catch (e) {
      placesLoaded = false;
      debugPrint('loadNearbyPlaces error: ${e.runtimeType}');
    } finally {
      _loadingPlaces = false;
    }
  }

  Future<void> _rebuildPlaceMarkers() async {
    final generation = ++_placeMarkerGeneration;
    final result = <Marker>{};
    final showAll =
        _showEmergencyPlaces && currentZoom >= 15 && selectedFilter == 'All';
    if (showAll || _highlight == 'Police Station') {
      result.addAll(
        await _markersFromPlaces(policePlaces, policeIcon, 'police'),
      );
    }
    if (showAll || _highlight == 'Hospital') {
      result.addAll(
        await _markersFromPlaces(hospitalPlaces, hospitalIcon, 'hospital'),
      );
    }
    if (showAll || _highlight == 'Fire Station') {
      result.addAll(await _markersFromPlaces(firePlaces, fireIcon, 'fire'));
    }
    if (!mounted || generation != _placeMarkerGeneration) return;
    placeMarkers = result;
    _rebuildAllMarkers();
  }

  Future<Set<Marker>> _markersFromPlaces(
    List<dynamic> places,
    BitmapDescriptor? icon,
    String prefix,
  ) async {
    final buckets = <String, List<Map<String, dynamic>>>{};
    final zoom = currentZoom;
    final cell = zoom >= 19
        ? 0.00015
        : zoom >= 17
        ? 0.0006
        : 0.003;
    final seen = <String>{};
    for (final raw in places) {
      if (raw is! Map) continue;
      final place = Map<String, dynamic>.from(raw);
      final geometry = place['geometry'];
      final location = geometry is Map ? geometry['location'] : null;
      if (location is! Map) continue;
      final lat = location['lat'];
      final lng = location['lng'];
      if (lat is! num ||
          lng is! num ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat.abs() > 90 ||
          lng.abs() > 180) {
        continue;
      }
      final id = (place['place_id'] ?? '$prefix:$lat:$lng').toString();
      if (!seen.add(id)) continue;
      final key = '${(lat / cell).floor()}:${(lng / cell).floor()}';
      buckets.putIfAbsent(key, () => []).add(place);
    }
    final result = <Marker>{};
    for (final entry in buckets.entries) {
      final group = entry.value;
      final place = group.first;
      final loc = place['geometry']['location'];
      final p = LatLng(
        (loc['lat'] as num).toDouble(),
        (loc['lng'] as num).toDouble(),
      );
      if (group.length == 1) {
        result.add(
          Marker(
            markerId: MarkerId('${prefix}_${place['place_id'] ?? entry.key}'),
            position: p,
            consumeTapEvents: true,
            icon: icon ?? BitmapDescriptor.defaultMarker,
            onTap: () => _onPlaceMarkerTap(place),
          ),
        );
      } else {
        final countIcon = await _createClusterIcon(
          group.length,
          color: const Color(0xff2563EB),
        );
        result.add(
          Marker(
            markerId: MarkerId('emergency_${prefix}_${entry.key}'),
            position: p,
            anchor: const Offset(0.5, 0.5),
            consumeTapEvents: true,
            icon: countIcon,
            onTap: () {
              if (currentZoom < 19) {
                moveCamera(p, math.min(currentZoom + 2, 20.0));
              } else {
                _showEmergencyGroup(group);
              }
            },
          ),
        );
      }
    }
    return result;
  }

  Future<void> _showEmergencyGroup(List<Map<String, dynamic>> group) async {
    if (!mounted || _sheetOpen || isNavigating) return;
    _sheetOpen = true;
    Map<String, dynamic>? chosen;
    try {
      chosen = await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        backgroundColor: _mapSurface,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text(
                  'Nearby emergency places',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              for (final place in group)
                ListTile(
                  leading: const Icon(
                    Icons.local_hospital_outlined,
                    color: _mapBlue,
                  ),
                  title: Text((place['name'] ?? 'Emergency place').toString()),
                  subtitle: Text(
                    (place['formatted_address'] ?? place['vicinity'] ?? '')
                        .toString(),
                  ),
                  onTap: () => Navigator.pop(c, place),
                ),
            ],
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
    if (mounted && chosen != null) _onPlaceMarkerTap(chosen);
  }

  void _onPlaceMarkerTap(dynamic place) {
    final placeId = place["place_id"];
    if (placeId == null) return;
    _selectPlace(placeId);
  }

  // ===============================
  // Search
  // ===============================
  // Debounce + "latest request wins": typing fast no longer shows old
  // results, and a result tap is never overwritten by a late answer.
  Timer? _searchDebounce;
  int _searchToken = 0;

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  void _closeMapSearch() {
    _searchDebounce?.cancel();
    _searchToken++;
    searchController.clear();
    _searchFocus.unfocus();
    if (!mounted) return;
    setState(() {
      searchResults = [];
      searching = false;
      _searchError = null;
    });
  }

  void searchLocation(String value, {bool immediate = false}) {
    _searchDebounce?.cancel();
    final token = ++_searchToken;
    final query = value.trim();
    _placeRequest++;

    if (!mounted) return;
    setState(() {
      searchResults = [];
      _searchError = null;
      searching = query.length >= 2;
    });

    if (query.length < 2) return;

    _searchDebounce = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 550),
      () async {
        if (!mounted || token != _searchToken) return;
        debugPrint('MAP SEARCH START: ${query.length} characters');
        try {
          final result = await placesService
              .searchPlaces(query, throwOnUnavailable: true)
              .timeout(const Duration(seconds: 18));
          if (!mounted || token != _searchToken) return;
          setState(() {
            searchResults = result.whereType<Map<String, dynamic>>().toList();
            searching = false;
          });
          debugPrint('MAP SEARCH RESULTS: ${searchResults.length}');
        } on TimeoutException {
          if (!mounted || token != _searchToken) return;
          setState(() {
            searching = false;
            _searchError = 'Search timed out. Tap Retry to try again.';
          });
          debugPrint('MAP SEARCH TIMEOUT');
        } catch (error) {
          if (!mounted || token != _searchToken) return;
          setState(() {
            searching = false;
            _searchError = 'Search unavailable. Check your internet and retry.';
          });
          debugPrint('MAP SEARCH ERROR: ${error.runtimeType}');
        }
      },
    );
  }

  Future<void> _onSearchResultTap(Map<String, dynamic> item) async {
    if (!mounted) return;
    AnalyticsService.log(AnalyticsEvent.locationSearch);
    _placeRequest++;
    _closeMapSearch();

    final lat = item['lat'];
    final lng = item['lng'];

    if (lat is num &&
        lng is num &&
        lat.isFinite &&
        lng.isFinite &&
        lat.abs() <= 90 &&
        lng.abs() <= 180) {
      final p = LatLng(lat.toDouble(), lng.toDouble());
      final title = (item['description'] ?? 'Searched location').toString();
      searchedMarker = Marker(
        markerId: const MarkerId('searched'),
        position: p,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        infoWindow: InfoWindow(title: title),
      );
      _rebuildAllMarkers();
      moveCamera(p, 16);
      _showLocationSheet(p, title, '');
      return;
    }

    final placeId = (item['place_id'] ?? '').toString();
    if (placeId.isEmpty) {
      _mapSnack('Location details unavailable. Try another result.');
      return;
    }
    await _selectPlace(placeId);
  }

  // ===============================
  // Unified place selection (search result OR marker tap)
  // ===============================
  Future<void> _selectPlace(String placeId) async {
    final request = ++_placeRequest;
    try {
      final place = await placesService
          .getPlaceDetails(placeId)
          .timeout(const Duration(seconds: 25));
      if (!mounted || request != _placeRequest || isNavigating) return;
      final location = place?['geometry']?['location'];
      final lat = location?['lat'];
      final lng = location?['lng'];
      if (place == null ||
          lat is! num ||
          lng is! num ||
          !lat.isFinite ||
          !lng.isFinite ||
          lat.abs() > 90 ||
          lng.abs() > 180) {
        _mapSnack('Location details unavailable. Try another result.');
        return;
      }
      final p = LatLng(lat.toDouble(), lng.toDouble());
      final title = (place['name'] ?? 'Selected place').toString();
      searchedMarker = Marker(
        markerId: const MarkerId('searched'),
        position: p,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        infoWindow: InfoWindow(title: title),
      );
      _rebuildAllMarkers();
      moveCamera(p, 16);
      _showLocationSheet(
        p,
        title,
        (place['formatted_address'] ?? place['vicinity'] ?? '').toString(),
        phone: place['formatted_phone_number']?.toString(),
      );
    } catch (e) {
      if (mounted && request == _placeRequest) {
        _mapSnack('Could not load place details. Please retry.');
      }
    }
  }

  // ===============================
  // Directions
  // ===============================
  Future<bool> getDirections({
    required double destinationLat,
    required double destinationLng,
    List<List<double>> extraAvoid = const [], // e.g. new incident ahead
    bool quiet = false, // re-route while navigating: no camera jump / snack
  }) async {
    if (!mounted || _routeLoading) return false;
    if (widget.samplePreview && !_reportsReady) {
      _mapSnack('Wait for both live and sample reports before comparing demo routes.');
      return false;
    }
    if (!widget.samplePreview &&
        (currentPosition == null ||
          (!_locationFresh && !_simulating) ||
          DateTime.now().difference(currentPosition!.timestamp) >
              const Duration(minutes: 5))) {
      if (!quiet) {
        _mapSnack('Refresh your current location before getting directions.');
      }
      return false;
    }
    final request = ++_routeRequest;
    final origin = widget.samplePreview
        ? _sampleOrigin
        : LatLng(currentPosition!.latitude, currentPosition!.longitude);
    setState(() {
      _routeLoading = true;
      if (!quiet && !isNavigating) {
        routeOptions = [];
        polylines = {};
        selectedRouteIndex = 0;
        distanceText = '';
        durationText = '';
        destinationLatLng = null;
      }
    });
    final finishRoute = quiet
        ? () {}
        : PerformanceService.begin(PerformanceOperation.routeCalculation);

    try {
      if (routeOptions.isEmpty && !isNavigating) {
        _cameraBeforeRoute = _lastCamera; // map state before the route
      }

      Map<String, dynamic>? response;
      try {
        response = await directionsService
            .getDirections(
              originLat: origin.latitude,
              originLng: origin.longitude,
              destLat: destinationLat,
              destLng: destinationLng,
              alternatives: true, // M5: get all candidate routes
              // M5: serious incidents on the way -> extra routes around them
              avoid: [
                ...extraAvoid,
                ...SafetyScoreService.hotspotsBetween(
                  oLat: origin.latitude,
                  oLng: origin.longitude,
                  dLat: destinationLat,
                  dLng: destinationLng,
                  incidents: incidents,
                ),
              ],
            )
            .timeout(const Duration(seconds: 25));
      } catch (e) {
        debugPrint("Alternative route request: ${e.runtimeType}");
      }

      if (!mounted || request != _routeRequest) return false;
      var options = response == null
          ? <_RouteOption>[]
          : _decodeRouteOptions(response);

      // A timeout, exception or unusable response must not skip single-route retry.
      if (options.isEmpty) {
        try {
          response = await directionsService
              .getDirections(
                originLat: origin.latitude,
                originLng: origin.longitude,
                destLat: destinationLat,
                destLng: destinationLng,
              )
              .timeout(const Duration(seconds: 18));
          if (!mounted || request != _routeRequest) return false;
          if (response != null) options = _decodeRouteOptions(response);
        } catch (e) {
          debugPrint("Single route request: ${e.runtimeType}");
        }
      }

      if (!mounted || request != _routeRequest) return false;
      if (response == null) {
        if (!quiet) {
          _mapSnack(
            "Couldn't get directions. Check your internet and try again.",
          );
        }
        return false;
      }

      if (options.isEmpty) {
        _mapSnack("No route returned for this destination.");
        return false;
      }
      destinationLatLng = LatLng(destinationLat, destinationLng);

      routeOptions = options;
      selectedRouteIndex = _reportsReady
          ? _safestRouteIndex()
          : _fastestRouteIndex();
      _drawRoutes();
      finishRoute();
      if (quiet) return true;

      if (mapController != null) {
        final swLat = origin.latitude < destinationLat
            ? origin.latitude
            : destinationLat;
        final swLng = origin.longitude < destinationLng
            ? origin.longitude
            : destinationLng;
        final neLat = origin.latitude > destinationLat
            ? origin.latitude
            : destinationLat;
        final neLng = origin.longitude > destinationLng
            ? origin.longitude
            : destinationLng;

        final bounds = LatLngBounds(
          southwest: LatLng(swLat, swLng),
          northeast: LatLng(neLat, neLng),
        );

        mapController!.animateCamera(CameraUpdate.newLatLngBounds(bounds, 80));
      }

      if (routeOptions.length > 1 && mounted) {
        final best = routeOptions[selectedRouteIndex];
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            // Floating above the ETA card so it never covers Cancel/Start.
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.all(12),
            duration: const Duration(seconds: 3),
            content: Text(
              "${!_reportsReady
                  ? "Route selected; safety data unavailable"
                  : selectedRouteIndex == _fastestRouteIndex()
                  ? "Fastest route selected"
                  : "Lower estimated risk route selected"} "
              "${_reportsReady ? "(estimated score ${best.safety.score}/100). " : ""}Tap Routes to switch.",
            ),
          ),
        );
      }
      return true;
    } catch (e) {
      if (mounted && request == _routeRequest) {
        _mapSnack('Unable to calculate a route. Try again.');
      }
      return false;
    } finally {
      finishRoute();
      if (mounted && request == _routeRequest) {
        setState(() => _routeLoading = false);
      }
    }
  }

  List<_RouteOption> _decodeRouteOptions(Map<String, dynamic> response) {
    final options = <_RouteOption>[];
    final raw = response['routes'];
    if (raw is! List) return options;
    for (final route in raw) {
      try {
        final leg = route['legs'][0];
        final decoded = PolylinePoints().decodePolyline(
          route['overview_polyline']['points'],
        );
        final pts = decoded
            .map((p) => LatLng(p.latitude, p.longitude))
            .toList();
        final seconds = (leg['duration']['value'] as num).toInt();
        if (pts.length < 2 || seconds <= 0) continue;
        if (pts.any(
          (p) =>
              !p.latitude.isFinite ||
              !p.longitude.isFinite ||
              p.latitude.abs() > 90 ||
              p.longitude.abs() > 180,
        )) {
          continue;
        }
        options.add(
          _RouteOption(
            points: pts,
            distanceText: leg['distance']['text'].toString(),
            durationText: leg['duration']['text'].toString(),
            durationSeconds: seconds,
            summary: (route['summary'] ?? '').toString(),
            safety: _scoreRoute(
              points: pts.map((p) => [p.latitude, p.longitude]).toList(),
              incidents: incidents,
            ),
          ),
        );
      } catch (_) {
        // Ignore malformed provider alternatives, keep valid routes.
      }
    }
    return options;
  }

  void _mapSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Tap anywhere on the map (or on an incident) -> sheet with distance,
  /// "Get directions" (route + distance/ETA card).
  void _onMapTap(LatLng p) {
    if (!mounted || isNavigating || _sheetOpen) return;
    if (kDebugMode) debugPrint('MAP TAP RECEIVED');
    _placeRequest++;
    _closeMapSearch();
    searchedMarker = Marker(
      markerId: const MarkerId('searched'),
      position: p,
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueViolet),
      infoWindow: const InfoWindow(title: 'Selected location'),
    );
    _rebuildAllMarkers();
    _showLocationSheet(
      p,
      'Selected location',
      '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
    );
  }

  Future<void> _showLocationSheet(
    LatLng p,
    String title,
    String subtitle, {
    String? phone,
  }) async {
    if (!mounted || _sheetOpen || isNavigating) return;
    _closeMapSearch();
    _sheetOpen = true;
    final origin = widget.samplePreview
        ? _sampleOrigin
        : currentPosition == null
            ? null
            : LatLng(currentPosition!.latitude, currentPosition!.longitude);
    final distance = origin == null
        ? null
        : Geolocator.distanceBetween(
            origin.latitude,
            origin.longitude,
            p.latitude,
            p.longitude,
          );
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: _mapSurface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (c) => SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const CircleAvatar(
                      backgroundColor: Color(0xffDBEAFE),
                      foregroundColor: _mapBlue,
                      child: Icon(Icons.place_outlined),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          color: _mapInk,
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                if (subtitle.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    subtitle,
                    style: TextStyle(color: _mapMuted, height: 1.45),
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  widget.samplePreview
                      ? 'Demo route origin: COMSATS area · not for travel'
                      : distance == null
                      ? 'Current location unavailable'
                      : '${(distance / 1000).toStringAsFixed(2)} km away (straight line)${_locationFresh ? "" : " · last known GPS"}',
                  style: TextStyle(color: _mapMuted),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: _mapBlue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 15),
                    ),
                    onPressed: () {
                      Navigator.pop(c);
                      getDirections(
                        destinationLat: p.latitude,
                        destinationLng: p.longitude,
                      );
                    },
                    icon: const Icon(Icons.directions_rounded),
                    label: Text(widget.samplePreview ? 'Compare demo routes' : 'Get directions'),
                  ),
                ),
                if (!widget.samplePreview && phone != null && phone.isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _callNumber(phone),
                      icon: const Icon(Icons.call),
                      label: const Text('Call place'),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    } finally {
      _sheetOpen = false;
    }
  }

  /// Draws the route to [target] as soon as the user's location is known
  /// (waits up to ~10 s on a cold start).
  Future<void> _routeToFocusWhenReady(LatLng target) async {
    for (
      int i = 0;
      i < 30 && (currentPosition == null || !_locationFresh);
      i++
    ) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
    }
    if (currentPosition == null || !_locationFresh) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("Waiting for your location — try again"),
          ),
        );
      }
      return;
    }
    await getDirections(
      destinationLat: target.latitude,
      destinationLng: target.longitude,
    );
  }

  // ===============================
  // M4 — Safety Score helpers
  // ===============================
  void _recomputeAreaSafety() {
    if (!mounted) return;

    if (widget.samplePreview) {
      setState(() => areaSafety = _reportsReady
          ? SafetyScoreService.scoreAt(
              lat: _sampleOrigin.latitude,
              lng: _sampleOrigin.longitude,
              incidents: incidents,
            )
          : null);
      return;
    }
    final position = currentPosition;

    if (position == null ||
        !_locationFresh ||
        !_reportsReady ||
        DateTime.now().difference(position.timestamp) >
            const Duration(minutes: 5)) {
      setState(() => areaSafety = null);
      return;
    }

    final result = SafetyScoreService.scoreAt(
      lat: position.latitude,
      lng: position.longitude,
      incidents: incidents,
    );

    setState(() => areaSafety = result);
  }

  // ===============================
  // M5 — Safe Route helpers
  // ===============================
  /// UC-09 BR-1 / FR-SR-01: the safer route is preferred over the
  /// fastest one only when the safety difference is significant
  /// (>= [significantSafetyGain] points) AND the detour is reasonable
  /// (at most 50 % or 10 minutes longer than the fastest route).
  // Small category points (Fire 3, Accident 3, others 2) give small score
  // differences: one incident near a route already makes it ~2 points worse.
  static const int significantSafetyGain = 2;
  static const double maxDetourFactor = 1.5;
  static const int maxDetourExtraSeconds = 600;

  int _fastestRouteIndex() {
    int f = 0;
    for (int i = 1; i < routeOptions.length; i++) {
      final d = routeOptions[i].durationSeconds;
      if (d > 0 && d < routeOptions[f].durationSeconds) f = i;
    }
    return f;
  }

  bool _detourOk(int i, int fastest) {
    final base = routeOptions[fastest].durationSeconds;
    final d = routeOptions[i].durationSeconds;
    if (base <= 0 || d <= 0) return true; // unknown durations
    final limit = (base * maxDetourFactor) > (base + maxDetourExtraSeconds)
        ? base * maxDetourFactor
        : (base + maxDetourExtraSeconds).toDouble();
    return d <= limit;
  }

  int _safestRouteIndex() {
    final fastest = _fastestRouteIndex();
    if (!_reportsReady) return fastest;
    int best = fastest;
    for (int i = 0; i < routeOptions.length; i++) {
      if (!_detourOk(i, fastest)) continue;
      final s = routeOptions[i].safety.score;
      final b = routeOptions[best].safety.score;
      // Safer wins; on equal safety the shorter one wins.
      if (s > b ||
          (s == b &&
              routeOptions[i].durationSeconds <
                  routeOptions[best].durationSeconds)) {
        best = i;
      }
    }
    // First prefer an incident-free corridor when the fastest route passes
    // a known active hazard and a reasonable alternative is available.
    final active = _activeIncidents;
    if (!RouteGuard.avoidsAll(_routePts(fastest), active)) {
      final alternatives = <int>[
        for (int i = 0; i < routeOptions.length; i++)
          if (_detourOk(i, fastest) &&
              RouteGuard.avoidsAll(_routePts(i), active))
            i,
      ];
      if (alternatives.isNotEmpty) {
        alternatives.sort((a, b) {
          final score = routeOptions[b].safety.score.compareTo(
            routeOptions[a].safety.score,
          );
          return score != 0
              ? score
              : routeOptions[a].durationSeconds.compareTo(
                  routeOptions[b].durationSeconds,
                );
        });
        return alternatives.first;
      }
    }
    final gain =
        routeOptions[best].safety.score - routeOptions[fastest].safety.score;
    return gain >= significantSafetyGain ? best : fastest;
  }

  /// FR-SR-04: re-score routes whenever incident data changes and switch
  /// only when the new route gives a meaningful improvement (BR-03).
  void _rescoreRoutes() {
    if (routeOptions.isEmpty) return;
    for (final r in routeOptions) {
      r.safety = _scoreRoute(
        points: r.points.map((p) => [p.latitude, p.longitude]).toList(),
        incidents: incidents,
      );
    }

    final candidate = _safestRouteIndex();
    final gain =
        routeOptions[candidate].safety.score -
        routeOptions[selectedRouteIndex].safety.score;

    if (_reportsReady &&
        !isNavigating &&
        candidate != selectedRouteIndex &&
        (gain >= significantSafetyGain ||
            (!RouteGuard.avoidsAll(
                  _routePts(selectedRouteIndex),
                  _activeIncidents,
                ) &&
                RouteGuard.avoidsAll(
                  _routePts(candidate),
                  _activeIncidents,
                )))) {
      selectedRouteIndex = candidate;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.all(12),
            content: Text(
              "Incident data changed — an alternative route was selected.",
            ),
          ),
        );
      }
    }
    _drawRoutes();
  }

  Color _routeColor(SafetyLevel level) {
    switch (level) {
      case SafetyLevel.safe:
        return Colors.greenAccent.shade400;
      case SafetyLevel.moderate:
        return Colors.amber;
      case SafetyLevel.unsafe:
        return Colors.redAccent;
    }
  }

  void _drawRoutes() {
    final selected = routeOptions[selectedRouteIndex];
    distanceText = selected.distanceText;
    durationText = selected.durationText;

    final newPolylines = <Polyline>{};
    for (int i = 0; i < routeOptions.length; i++) {
      final r = routeOptions[i];
      final isSelected = i == selectedRouteIndex;
      newPolylines.add(
        Polyline(
          polylineId: PolylineId("route_$i"),
          points: r.points,
          width: isSelected ? 7 : 5,
          color: isSelected
              ? (_reportsReady && _clearanceAvailable
                    ? (r.safety.activeHazardCount > 0
                          ? Colors.redAccent
                          : _routeColor(r.safety.level))
                    : _mapBlue)
              : Colors.grey.withValues(alpha: 0.7),
          zIndex: isSelected ? 2 : 1,
          consumeTapEvents: true,
          onTap: () => _selectRoute(i),
        ),
      );
    }

    if (mounted) {
      setState(() {
        polylines = newPolylines;
      });
    }
  }

  // ===============================
  // In-app navigation (Start / Cancel) — replaces external Google Maps launch
  // ===============================
  void startNavigation({bool simulate = false}) {
    if (widget.samplePreview) return;
    if (simulate && !_allowRouteTests) return;
    if (isNavigating ||
        destinationLatLng == null ||
        routeOptions.isEmpty ||
        _routeLoading) {
      return;
    }
    if (!simulate &&
        (!_locationFresh ||
            currentPosition == null ||
            DateTime.now().difference(currentPosition!.timestamp) >
                const Duration(minutes: 5))) {
      _mapSnack('Refresh GPS before starting navigation.');
      return;
    }
    _navigationGeneration++;
    _resetProposal();
    _lastAutoReroute = DateTime(2000);
    _ignoredHazards.clear();
    _hazardSearchAttempts.clear();
    _hazard = null;

    // Clean navigation view: close search results / legend highlight.
    _closeMapSearch();
    setState(() {
      isNavigating = true;
      searchResults = [];
    });

    _navigationSub?.cancel();
    _navigationSub = null;
    _stopSimulation();
    if (simulate) {
      _startSimulation();
      return;
    }
    _checkRouteHazard(force: true);
    _navigationSub =
        Geolocator.getPositionStream(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 5,
          ),
        ).listen(
          _onNavPosition,
          onError: (Object error) {
            if (mounted && isNavigating) {
              setState(() {
                _locationFresh = false;
                _resetProposal();
              });
              _mapSnack("GPS updates unavailable. Check location settings.");
            }
          },
        );
  }

  /// One position update while navigating (real GPS or the simulator).
  void _onNavPosition(Position position) {
    if (!mounted || !isNavigating) return;
    currentPosition = position;
    _locationFresh =
        !_simulating &&
        position.accuracy <= 100 &&
        DateTime.now().difference(position.timestamp).abs() <=
            const Duration(seconds: 60);

    meMarker = Marker(
      markerId: const MarkerId("me"),
      position: LatLng(position.latitude, position.longitude),
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
      infoWindow: InfoWindow(
        title: _simulating ? "You (simulated drive)" : "You are here",
      ),
    );

    _rebuildAllMarkers();
    _recomputeAreaSafety();
    _checkRouteHazard();
    // Keep the map overview visible while the driver reviews alternatives.
    if (!_reviewPending) {
      moveCamera(LatLng(position.latitude, position.longitude), 17);
    }
    _checkOffRoute();
  }

  // ===============================
  // Live Route Guard (incident on the route while navigating)
  // ===============================
  List<List<double>> _routePts(int i) =>
      routeOptions[i].points.map((p) => [p.latitude, p.longitude]).toList();

  List<IncidentModel> get _activeIncidents =>
      RouteDemoPolicy.routeEvidence(
            incidents,
            simulating: _simulating && _allowRouteTests,
            allowSamplePreview: widget.samplePreview || EvaluationFirebase.enabled,
          )
          .where(
            (i) =>
                !i.resolved &&
                i.createdAt != null &&
                !i.createdAt!.isAfter(
                  DateTime.now().add(const Duration(minutes: 1)),
                ) &&
                IncidentStatusService.isActive(i, _votes[i.id]) &&
                SafetyScoreService.isPublicStatus(i.status) &&
                SafetyScoreService.isSupportedCategory(i.category),
          )
          .toList();

  RouteSafetyResult _scoreRoute({
    required List<List<double>> points,
    required List<IncidentModel> incidents,
  }) => SafetyScoreService.scoreRoute(
    points: points,
    incidents: RouteDemoPolicy.routeEvidence(
      incidents,
      simulating: _simulating && _allowRouteTests,
      allowSamplePreview: widget.samplePreview || EvaluationFirebase.enabled,
    ),
    activeHazards: _activeIncidents,
  );

  bool get _navigationFixUsable {
    final p = currentPosition;
    return p != null &&
        (_simulating ||
            (_locationFresh &&
                p.accuracy <= 100 &&
                DateTime.now().difference(p.timestamp).abs() <=
                    const Duration(seconds: 60)));
  }

  List<double> _positionPoint(Position p) => [p.latitude, p.longitude];
  List<List<double>> _optionPoints(_RouteOption r) =>
      r.points.map((p) => [p.latitude, p.longitude]).toList();

  void _resetProposal() {
    _proposalGeneration++;
    _findingAlternative = false;
    _proposalOptions = [];
    _previewIndex = 0;
    _reviewPending = false;
    _proposalOrigin = null;
    _proposalAt = null;
    _proposalHazardId = null;
    _proposalMessage = null;
  }

  bool _candidateUsable(_RouteOption route) {
    final origin = _proposalOrigin, at = _proposalAt;
    final p = currentPosition, dest = destinationLatLng;
    if (!isNavigating ||
        origin == null ||
        at == null ||
        p == null ||
        dest == null ||
        !_reportsReady ||
        !_navigationFixUsable ||
        _hazard == null ||
        _hazard?.incident.id != _proposalHazardId) {
      return false;
    }
    return RouteGuard.candidateCurrent(
      route: _optionPoints(route),
      requestedOrigin: _positionPoint(origin),
      current: _positionPoint(p),
      destination: [dest.latitude, dest.longitude],
      age: DateTime.now().difference(at),
    );
  }

  Set<String> _candidateHazards(_RouteOption route, Position position) {
    final remaining = RouteGuard.remainingRoute(
      _optionPoints(route),
      _positionPoint(position),
    );
    return {
      for (final i in _activeIncidents)
        if (RouteGuard.passesNear(remaining, i)) i.id,
    };
  }

  bool get _proposalUsable {
    final route = _proposedRoute;
    return route != null && _candidateUsable(route);
  }

  Color _previewColor(_RouteOption route) {
    final p = currentPosition;
    if (p == null || !_candidateUsable(route)) return Colors.grey;
    return _candidateHazards(route, p).isEmpty
        ? const Color(0xff059669)
        : const Color(0xffD97706);
  }

  Set<Polyline> get _visiblePolylines {
    if (!isNavigating || _hazard == null || routeOptions.isEmpty) {
      return polylines;
    }
    // During an incident, never confuse old origin-based alternatives with
    // freshly calculated candidates. The active route remains unchanged.
    return {
      Polyline(
        polylineId: const PolylineId('hazard_current'),
        points: routeOptions[selectedRouteIndex].points,
        color: Colors.redAccent,
        width: 7,
        zIndex: 2,
      ),
      for (int i = 0; i < _proposalOptions.length; i++)
        if (_candidateUsable(_proposalOptions[i]))
          Polyline(
            polylineId: PolylineId('hazard_preview_$i'),
            points: _proposalOptions[i].points,
            color: _previewColor(_proposalOptions[i]),
            width: i == _previewIndex ? 8 : 5,
            zIndex: i == _previewIndex ? 4 : 3,
            consumeTapEvents: true,
            onTap: () => _previewAlternative(i),
          ),
    };
  }

  void _previewAlternative(int i) {
    if (!mounted ||
        _confirmingRisk ||
        i < 0 ||
        i >= _proposalOptions.length ||
        !_candidateUsable(_proposalOptions[i])) {
      return;
    }
    setState(() => _previewIndex = i);
  }

  Future<void> _fitAlternativePreview(int generation) async {
    if (!mounted ||
        generation != _proposalGeneration ||
        !_proposalUsable ||
        mapController == null ||
        currentPosition == null) {
      return;
    }
    final p = currentPosition!;
    final pts = <List<double>>[
      ...RouteGuard.remainingRoute(
        _routePts(selectedRouteIndex),
        _positionPoint(p),
      ),
      for (final r in _proposalOptions)
        if (_candidateUsable(r)) ..._optionPoints(r),
    ];
    if (pts.length < 2) return;
    final lat = pts.map((v) => v[0]);
    final lng = pts.map((v) => v[1]);
    try {
      await mapController!.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(lat.reduce(math.min), lng.reduce(math.min)),
            northeast: LatLng(lat.reduce(math.max), lng.reduce(math.max)),
          ),
          36,
        ),
      );
    } catch (_) {
      // A map can be resized or disposed while the preview is opening.
    }
  }

  /// Nearest reported active hazard ahead; warn even if only cached evidence exists.
  void _checkRouteHazard({bool force = false}) {
    if (!isNavigating || routeOptions.isEmpty || currentPosition == null) {
      if (_hazard != null && mounted) {
        setState(() {
          _hazard = null;
          _resetProposal();
        });
      }
      return;
    }
    if (_rerouting) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastGuardCheck).inSeconds < 2) return;
    _lastGuardCheck = now;
    if (!_navigationFixUsable) {
      if (_proposedRoute != null || _findingAlternative) {
        setState(_resetProposal);
      }
      return;
    }
    final h = RouteGuard.hazardAhead(
      route: _routePts(selectedRouteIndex),
      me: _positionPoint(currentPosition!),
      activeIncidents: _activeIncidents,
      ignoreIds: _ignoredHazards,
    );
    final changed = h?.incident.id != _hazard?.incident.id;
    if (mounted) {
      setState(() {
        _hazard = h;
        if (changed) _resetProposal();
        if (!_reportsReady &&
            (_findingAlternative || _proposalOptions.isNotEmpty)) {
          _resetProposal();
        }
        if (_proposalOptions.isNotEmpty && !_proposalUsable) {
          _resetProposal();
          _reviewPending = h != null;
          _proposalMessage =
              'Position or route data changed. Find fresh alternatives.';
        }
      });
    }
    if (h != null && changed) {
      unawaited(HapticFeedback.heavyImpact());
    }
    if (h != null &&
        _reportsReady &&
        !_findingAlternative &&
        _proposalHazardId != h.incident.id &&
        _proposalMessage == null &&
        now.difference(
              _hazardSearchAttempts[h.incident.id] ?? DateTime(2000),
            ) >=
            const Duration(seconds: 45)) {
      unawaited(_prepareAlternative());
    }
  }

  /// Fetch alternatives without replacing the route being navigated.
  Future<void> _prepareAlternative() async {
    final h = _hazard, origin = currentPosition, dest = destinationLatLng;
    if (!mounted ||
        !isNavigating ||
        h == null ||
        origin == null ||
        dest == null ||
        !_navigationFixUsable ||
        !_reportsReady ||
        _findingAlternative ||
        _rerouting ||
        _routeLoading) {
      return;
    }
    _hazardSearchAttempts[h.incident.id] = DateTime.now();
    final generation = ++_proposalGeneration;
    final nav = _navigationGeneration;
    final oldRoute = routeOptions[selectedRouteIndex];
    final avoid = <List<double>>[
      [h.incident.latitude, h.incident.longitude],
      for (final i
          in _activeIncidents
              .where(
                (i) =>
                    i.id != h.incident.id &&
                    RouteGuard.passesNear(
                      RouteGuard.remainingRoute(
                        _optionPoints(oldRoute),
                        _positionPoint(origin),
                      ),
                      i,
                    ),
              )
              .take(2))
        [i.latitude, i.longitude],
    ];
    setState(() {
      _findingAlternative = true;
      _reviewPending = true;
      _proposalHazardId = h.incident.id;
      _proposalOptions = [];
      _previewIndex = 0;
      _proposalMessage = null;
    });
    bool stillCurrent() =>
        mounted &&
        isNavigating &&
        generation == _proposalGeneration &&
        nav == _navigationGeneration &&
        _hazard?.incident.id == h.incident.id &&
        routeOptions.isNotEmpty &&
        identical(routeOptions[selectedRouteIndex], oldRoute);
    final candidates = <_RouteOption>[];
    bool searchFailed = false;
    void merge(Map<String, dynamic>? response) {
      if (response == null) return;
      final oldRemaining = RouteGuard.remainingRoute(
        _optionPoints(oldRoute),
        _positionPoint(origin),
      );
      final active = _activeIncidents;
      Set<String> blocked(List<List<double>> pts) => {
        for (final i in active)
          if (RouteGuard.passesNear(pts, i)) i.id,
      };
      for (final route in _decodeRouteOptions(response)) {
        final pts = _optionPoints(route);
        final valid = RouteGuard.candidateCurrent(
          route: pts,
          requestedOrigin: _positionPoint(origin),
          current: _positionPoint(origin),
          destination: [dest.latitude, dest.longitude],
          age: Duration.zero,
        );
        final hazards = blocked(pts);
        if (kDebugMode) {
          debugPrint(
            'HAZARD_QA endpoints start=${RouteGuard.dist(pts.first, _positionPoint(origin)).toStringAsFixed(1)}m '
            'end=${RouteGuard.dist(pts.last, [dest.latitude, dest.longitude]).toStringAsFixed(1)}m',
          );
          debugPrint(
            'HAZARD_QA candidate=${route.durationSeconds}s '
            'originOk=$valid blocked=${hazards.length}',
          );
        }
        if (!valid) continue;
        // Do not call a duplicate of the current road an alternative. Keep
        // paths with different hazard exposure even if geometry is close.
        if (setEquals(hazards, blocked(oldRemaining)) &&
            RouteGuard.sameCandidatePath(pts, oldRemaining)) {
          if (kDebugMode) {
            debugPrint('HAZARD_QA rejected=current-path');
          }
          continue;
        }
        if (candidates.any(
          (r) =>
              setEquals(hazards, blocked(_optionPoints(r))) &&
              RouteGuard.sameCandidatePath(pts, _optionPoints(r)),
        )) {
          continue;
        }
        candidates.add(route);
      }
    }

    try {
      try {
        final result = await directionsService
            .getDirections(
              originLat: origin.latitude,
              originLng: origin.longitude,
              destLat: dest.latitude,
              destLng: dest.longitude,
              alternatives: true,
              avoid: avoid,
              hazardPreview: true,
            )
            .timeout(const Duration(seconds: 25));
        if (!stillCurrent()) return;
        searchFailed = result == null;
        merge(result);
      } catch (_) {
        searchFailed = true;
      }
      if (!stillCurrent()) return;
      // Search for a clear detour, but preserve first-search alternatives even
      // if the second provider request times out or fails.
      if (!candidates.any(
        (r) => RouteGuard.avoidsAll(_optionPoints(r), _activeIncidents),
      )) {
        try {
          final detours = await directionsService
              .getHazardDetours(
                originLat: origin.latitude,
                originLng: origin.longitude,
                destLat: dest.latitude,
                destLng: dest.longitude,
                avoid: avoid,
                hazardPreview: true,
              )
              .timeout(const Duration(seconds: 25));
          if (!stillCurrent()) return;
          searchFailed = searchFailed || detours == null;
          merge(detours);
        } catch (_) {
          searchFailed = true;
        }
      }
      if (!stillCurrent()) return;
      final latest = currentPosition;
      final at = DateTime.now();
      if (latest == null ||
          !_reportsReady ||
          !_navigationFixUsable ||
          RouteGuard.dist(_positionPoint(origin), _positionPoint(latest)) >
              RouteGuard.offRouteMeters) {
        setState(
          () => _proposalMessage =
              'Position or report data changed. Find fresh alternatives.',
        );
        return;
      }
      candidates.removeWhere(
        (r) => !RouteGuard.candidateCurrent(
          route: _optionPoints(r),
          requestedOrigin: _positionPoint(origin),
          current: _positionPoint(latest),
          destination: [dest.latitude, dest.longitude],
          age: Duration.zero,
        ),
      );
      for (final r in candidates) {
        r.safety = _scoreRoute(
          points: RouteGuard.remainingRoute(
            _optionPoints(r),
            _positionPoint(latest),
          ),
          incidents: incidents,
        );
      }
      candidates.sort((a, b) {
        final risk = _candidateHazards(
          a,
          latest,
        ).length.compareTo(_candidateHazards(b, latest).length);
        if (risk != 0) return risk;
        final score = b.safety.score.compareTo(a.safety.score);
        return score != 0
            ? score
            : a.durationSeconds.compareTo(b.durationSeconds);
      });
      final clear = candidates
          .where((r) => _candidateHazards(r, latest).isEmpty)
          .length;
      setState(() {
        _proposalOrigin = origin;
        _proposalAt = at;
        _proposalOptions = candidates.take(4).toList();
        _previewIndex = 0;
        _proposalMessage = candidates.isEmpty
            ? (searchFailed
                  ? 'Route search incomplete. No distinct usable alternative confirmed.'
                  : 'No distinct usable alternative returned. Current route unchanged.')
            : clear == 0
            ? 'No hazard-free route found. All displayed routes have known risk.'
            : '$clear lower-exposure candidate(s) found. Choose a route.';
      });
      if (kDebugMode) {
        debugPrint('HAZARD_QA preview=${_proposalOptions.length} clear=$clear');
      }
      if (_proposalUsable) unawaited(_fitAlternativePreview(generation));
    } catch (e) {
      if (stillCurrent()) {
        setState(
          () => _proposalMessage =
              'Route search failed. Current route unchanged.',
        );
        debugPrint('HAZARD_QA preview error: ${e.runtimeType}');
      }
    } finally {
      if (stillCurrent()) setState(() => _findingAlternative = false);
    }
  }

  Future<void> _acceptAlternative() async {
    if (_confirmingRisk) return;
    final route = _proposedRoute;
    if (route == null || !_candidateUsable(route)) {
      if (mounted) {
        setState(() {
          _resetProposal();
          _reviewPending = _hazard != null;
        });
        unawaited(_prepareAlternative());
      }
      return;
    }
    final generation = _proposalGeneration;
    final risk = _candidateHazards(route, currentPosition!);
    if (risk.isNotEmpty) {
      _confirmingRisk = true;
      bool? confirmed;
      try {
        confirmed = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Route has active hazard reports'),
            content: Text(
              '${risk.length} known active report(s) remain near this route. '
              'This is not a safe-route recommendation. Choose a different route '
              'or stop somewhere safe if necessary.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Back'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Use with caution'),
              ),
            ],
          ),
        );
      } finally {
        _confirmingRisk = false;
      }
      if (confirmed != true) return;
    }
    // Revalidate AFTER confirmation. Do not accept a stale result or a route
    // whose hazard exposure changed while the confirmation was visible.
    if (!mounted ||
        generation != _proposalGeneration ||
        !identical(route, _proposedRoute) ||
        !_candidateUsable(route) ||
        !setEquals(risk, _candidateHazards(route, currentPosition!))) {
      if (mounted && isNavigating) {
        _mapSnack('Route conditions changed. Find fresh alternatives.');
      }
      return;
    }
    final me = _positionPoint(currentPosition!);
    final pts = _optionPoints(route);
    final progress = RouteGuard.project(pts, me);
    if (progress == null) return;
    route.safety = _scoreRoute(points: pts, incidents: incidents);
    final nextHazard = RouteGuard.hazardAhead(
      route: pts,
      me: me,
      activeIncidents: _activeIncidents,
      ignoreIds: _ignoredHazards,
    );
    setState(() {
      routeOptions = [route];
      selectedRouteIndex = 0;
      _simMeters = progress.alongMeters;
      _resetProposal();
      _hazard = nextHazard;
      // Retain the warning after an explicit risky choice. Do not repeatedly
      // interrupt navigation for the same acknowledged candidate.
      if (nextHazard != null) {
        _proposalHazardId = nextHazard.incident.id;
        _proposalMessage =
            'Selected route still has a known hazard. Find another route when safe.';
      }
    });
    _drawRoutes();
    moveCamera(LatLng(me[0], me[1]), 17);
    if (kDebugMode) {
      debugPrint(
        'HAZARD_QA selected=${route.durationSeconds}s '
        'remainingHazards=${risk.length} simulation=$_simulating',
      );
    }
    _mapSnackFloating(
      risk.isEmpty
          ? 'Route switched. No known active reports in the remaining corridor; not a safety guarantee.'
          : 'Route switched with active hazard warning. Proceed only if safe.',
    );
    _checkRouteHazard(force: true);
  }

  /// Left the route by > 120 m -> new route from here (max every 30 s).
  void _checkOffRoute() {
    if (!isNavigating || routeOptions.isEmpty || currentPosition == null) {
      return;
    }
    if (_rerouting ||
        _simulating ||
        !_navigationFixUsable ||
        _findingAlternative ||
        _reviewPending) {
      return;
    }
    final off = RouteGuard.distanceToRoute(_routePts(selectedRouteIndex), [
      currentPosition!.latitude,
      currentPosition!.longitude,
    ]);
    if (off < RouteGuard.offRouteMeters) return;
    if (DateTime.now().difference(_lastAutoReroute).inSeconds < 30) return;
    _lastAutoReroute = DateTime.now();
    _rerouteFromHere(reason: "You left the route");
  }

  /// Recalculate after leaving the road or on explicit request. Do not use
  /// this for hazard proposals: those must be accepted separately.
  Future<void> _rerouteFromHere({String? reason}) async {
    if (!isNavigating ||
        destinationLatLng == null ||
        currentPosition == null ||
        _rerouting ||
        _routeLoading ||
        !_navigationFixUsable) {
      return;
    }
    final generation = _navigationGeneration;
    setState(() {
      _resetProposal();
      _rerouting = true;
    });
    try {
      final updated = await getDirections(
        destinationLat: destinationLatLng!.latitude,
        destinationLng: destinationLatLng!.longitude,
        quiet: true,
      );
      if (!mounted ||
          generation != _navigationGeneration ||
          !isNavigating ||
          !updated ||
          routeOptions.isEmpty) {
        return;
      }
      final r = routeOptions[selectedRouteIndex];
      _simMeters =
          RouteGuard.project(
            _routePts(selectedRouteIndex),
            _positionPoint(currentPosition!),
          )?.alongMeters ??
          0;
      _mapSnackFloating(
        '${reason ?? "Route updated"} — ${r.durationText}. Risk is estimated.',
      );
    } finally {
      if (mounted && generation == _navigationGeneration) {
        setState(() {
          _rerouting = false;
        });
        _checkRouteHazard(force: true);
      }
    }
  }

  void _ignoreHazard() {
    final h = _hazard;
    if (h == null) return;
    _ignoredHazards.add(h.incident.id);
    setState(() {
      _hazard = null;
      _resetProposal();
    });
  }

  /// User picks another route (tap on a grey route or in the Routes list).
  void _selectRoute(int i) {
    if (i < 0 ||
        i >= routeOptions.length ||
        _rerouting ||
        (isNavigating && _hazard != null)) {
      return;
    }
    setState(() {
      selectedRouteIndex = i;
      _resetProposal();
      _hazard = null;
    });
    _drawRoutes();
    if (isNavigating) {
      if (_simulating && currentPosition != null) {
        // continue the simulated drive from the nearest point of this route
        final pts = _routePts(i);
        _simMeters =
            RouteGuard.project(
              pts,
              _positionPoint(currentPosition!),
            )?.alongMeters ??
            0;
      }
      _mapSnackFloating(
        'Switched to route ${i + 1}: ${_reportsReady ? "estimated safety ${routeOptions[i].safety.score}/100" : "safety unavailable"}, ${routeOptions[i].durationText}',
      );
      _checkRouteHazard(force: true);
    }
  }

  void _mapSnackFloating(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(12),
        duration: const Duration(seconds: 5),
        content: Text(msg),
      ),
    );
  }

  /// Bottom sheet: all routes with safety + time; choose another one.
  void _showRouteChooser() {
    if (routeOptions.isEmpty) return;
    if (isNavigating && _hazard != null) {
      if (_findingAlternative) return;
      if (_proposalUsable) {
        // The live banner already contains the fresh choices. Never reopen
        // the stale pre-navigation route list during hazard handling.
        _mapSnack(
          'Tap an alternative on the map or in the alert, then Use route.',
        );
      } else {
        unawaited(_prepareAlternative());
      }
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _mapSurface,
      isScrollControlled: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .72,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Text(
                  widget.samplePreview ? 'Compare demo routes · not for travel' : 'Choose a route',
                  style: TextStyle(
                    color: _mapInk,
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              for (int i = 0; i < routeOptions.length; i++)
                ListTile(
                  leading: Icon(
                    i == selectedRouteIndex
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    color: _mapInk,
                  ),
                  title: Text(
                    "Route ${i + 1} · ${routeOptions[i].durationText}\n"
                    "${routeOptions[i].distanceText}",
                    style: TextStyle(
                      color: _mapInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    "${_reportsReady ? "${routeOptions[i].safety.activeHazardCount > 0 ? "Active hazard · " : ""}${routeOptions[i].safety.incidentsNearRoute} incident(s) near route" : "Safety data unavailable"}"
                    "${i == _fastestRouteIndex() ? " · fastest" : ""}",
                    style: TextStyle(color: _mapMuted),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _reportsReady && _clearanceAvailable
                          ? (routeOptions[i].safety.activeHazardCount > 0
                                ? Colors.redAccent
                                : _routeColor(routeOptions[i].safety.level))
                          : const Color(0xffDBEAFE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _reportsReady
                          ? "${_clearanceAvailable ? "" : "~"}${routeOptions[i].safety.score}"
                          : "—",
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(c);
                    _selectRoute(i);
                  },
                ),
              if (isNavigating)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _mapActionInk,
                      side: BorderSide(color: _mapColors.outline),
                    ),
                    onPressed: () {
                      Navigator.pop(c);
                      _rerouteFromHere(reason: "Recalculated");
                    },
                    icon: const Icon(Icons.refresh),
                    label: const Text("Recalculate safest route from here"),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ===============================
  // Route Test mode (fake scenarios + drive simulator)
  // ===============================
  void _onDemoAccessChanged() {
    if (!mounted) return;
    if (!_allowRouteTests && (_simulating || _localTestIncidents.isNotEmpty)) {
      // Invalidate outstanding routing requests and restore actual GPS.
      cancelNavigation();
      return;
    }
    setState(() {
      if (!_allowRouteTests) testMode = false;
    });
  }

  void _startSimulation() {
    if (!_allowRouteTests || routeOptions.isEmpty) return;
    _simMeters = 0;
    _simTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !_allowRouteTests) {
        cancelNavigation();
        return;
      }
      if (!mounted || !isNavigating || routeOptions.isEmpty) {
        _stopSimulation();
        return;
      }
      // Only the demo pauses for a decision; real GPS always continues.
      if (_hazard != null && _reviewPending) {
        // The simulated vehicle waits for a decision even if search returns no
        // route. Real GPS is never paused. Keep checking proposal expiry.
        _checkRouteHazard();
        return;
      }
      final pts = _routePts(selectedRouteIndex);
      _simMeters += _simSpeedMps;
      final total = RouteGuard.length(pts);
      final p = RouteGuard.pointAlong(pts, _simMeters);
      _onNavPosition(
        Position(
          latitude: p[0],
          longitude: p[1],
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: _simSpeedMps,
          speedAccuracy: 0,
        ),
      );
      if (_simMeters >= total) {
        cancelNavigation();
        _mapSnackFloating("Simulation: destination reached.");
      }
    });
    // Recompute against the isolated demo evidence as soon as simulation starts.
    _rescoreRoutes();
    _checkRouteHazard(force: true);
    setState(() {});
  }

  void _stopSimulation() {
    _simTimer?.cancel();
    _simTimer = null;
  }

  /// Local-only demo incidents. Validate the entire batch before inserting.
  Future<void> _addTestIncidentsAhead(List<double> distances) async {
    if (!_allowRouteTests || !mounted) return;
    if (!_simulating || !isNavigating || routeOptions.isEmpty) {
      _mapSnack('Start simulated driving before adding test incidents.');
      return;
    }
    final position = currentPosition;
    if (position == null) {
      _mapSnack('Wait for the simulated position to update.');
      return;
    }
    final pts = _routePts(selectedRouteIndex);
    final from = RouteGuard.project(pts, _positionPoint(position));
    if (from == null || from.sideMeters > RouteGuard.offRouteMeters) {
      _mapSnack('Current simulated position is not on the selected route.');
      return;
    }
    final targets = RouteDemoPolicy.targets(
      distances: distances,
      from: from.alongMeters,
      routeLength: RouteGuard.length(pts),
      existingCount: _localTestIncidents.length,
    );
    if (targets == null) {
      _mapSnack(
        'Use distinct distances of at least 30 m within the remaining route. Maximum 12 local incidents. No incidents added.',
      );
      return;
    }
    final points = targets.map((target) {
      final p = RouteGuard.pointAlong(pts, target);
      return LatLng(p[0], p[1]);
    }).toList();
    _insertLocalTestIncidents(points);
  }

  Future<void> _addTestIncidentAt(LatLng p) async {
    if (!_allowRouteTests || !mounted) return;
    if (!_simulating) {
      _mapSnack('Start simulated driving before adding a local demo incident.');
      return;
    }
    _insertLocalTestIncidents([p]);
  }

  void _insertLocalTestIncidents(List<LatLng> points) {
    if (!_allowRouteTests || !mounted || !_simulating || points.isEmpty) {
      return;
    }
    if (_localTestIncidents.length + points.length >
        RouteDemoPolicy.maxIncidents) {
      _mapSnack('Maximum 12 local incidents. Clear test incidents first.');
      return;
    }
    final now = DateTime.now();
    final category = _testCategory;
    for (var index = 0; index < points.length; index++) {
      final p = points[index];
      final id = 'local-test-${now.microsecondsSinceEpoch}-$index';
      _localTestIncidents.add(
        IncidentModel(
          id: id,
          reportId: id,
          category: category,
          description: 'Local demo only',
          latitude: p.latitude,
          longitude: p.longitude,
          address: 'Test scenario',
          gpsAccuracy: 5,
          imageUrl: '',
          status: 'Verified',
          createdAt: now,
          isTest: true,
        ),
      );
    }
    // A changed demo scenario must not reuse a stale alternative proposal.
    _resetProposal();
    _hazardSearchAttempts.clear();
    _applyIncidentStatus();
    _rebuildAllMarkers();
    _mapSnackFloating(
      '${points.length} local TEST $category incident(s) added. Nothing uploaded.',
    );
  }

  Future<void> _clearMyTestIncidents() async {
    if (!_allowRouteTests || !mounted) return;
    _localTestIncidents.clear();
    _resetProposal();
    _hazardSearchAttempts.clear();
    _applyIncidentStatus();
    _rebuildAllMarkers();
    _mapSnackFloating('Local test incidents removed.');
  }

  void _showTestPanel() {
    if (!_allowRouteTests || !mounted) return;
    String distanceChoice = '400';
    String customDistances = '1000, 5000';
    final position = currentPosition;
    final route = routeOptions.isEmpty
        ? <List<double>>[]
        : _routePts(selectedRouteIndex);
    final projection = position == null
        ? null
        : RouteGuard.project(route, _positionPoint(position));
    final remaining = projection == null
        ? null
        : RouteGuard.length(route) - projection.alongMeters;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: _mapSurface,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => ValueListenableBuilder<DemoAccessState>(
        valueListenable: RouteDemoAccess.state,
        builder: (c, access, _) {
          if (!access.enabled || !_allowRouteTests) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Demo mode is off or access is unavailable.'),
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            );
          }
          return StatefulBuilder(
            builder: (c, setSheet) {
              final colors = Theme.of(c).colorScheme;
              Widget btn(IconData icon, String text, VoidCallback? onTap) =>
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.onSurface,
                          side: BorderSide(color: colors.outline),
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                        ),
                        onPressed: onTap,
                        icon: Icon(icon),
                        label: Text(text),
                      ),
                    ),
                  );
              return SafeArea(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    4,
                    16,
                    8 + MediaQuery.viewInsetsOf(c).bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "Authorized Route Test Lab",
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Simulation uses local hazards only. Real reports are not used for demo routing. No Firebase writes. Use while stationary.',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: testMode,
                        title: Text(
                          "Long-press map = add test incident",
                          style: TextStyle(color: colors.onSurface),
                        ),
                        onChanged: (v) {
                          if (!_allowRouteTests || !mounted) return;
                          setState(() => testMode = v);
                          setSheet(() {});
                        },
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final cat in RouteTestService.categories)
                            ChoiceChip(
                              label: Text(cat),
                              selected: _testCategory == cat,
                              onSelected: (_) {
                                if (!_allowRouteTests || !mounted) return;
                                setState(() => _testCategory = cat);
                                setSheet(() {});
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Incident distance ahead (along route)',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (remaining != null)
                        Text(
                          'Remaining at panel open: ${(remaining / 1000).toStringAsFixed(2)} km. Rechecked when adding.',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      Text(
                        '${_localTestIncidents.length} / ${RouteDemoPolicy.maxIncidents} local test incidents',
                      ),
                      DropdownButton<String>(
                        isExpanded: true,
                        value: distanceChoice,
                        items: const [
                          DropdownMenuItem(value: '100', child: Text('100 m')),
                          DropdownMenuItem(value: '400', child: Text('400 m')),
                          DropdownMenuItem(value: '1000', child: Text('1 km')),
                          DropdownMenuItem(value: '5000', child: Text('5 km')),
                          DropdownMenuItem(
                            value: '10000',
                            child: Text('10 km'),
                          ),
                          DropdownMenuItem(
                            value: 'custom',
                            child: Text('Custom / multiple distances'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setSheet(() => distanceChoice = value);
                          }
                        },
                      ),
                      if (distanceChoice == 'custom') ...[
                        TextFormField(
                          initialValue: customDistances,
                          decoration: const InputDecoration(
                            labelText: 'Distances in meters',
                            hintText: '400, 1000, 5000',
                            helperText:
                                'Separate multiple distances with commas.',
                            helperMaxLines: 2,
                          ),
                          keyboardType: TextInputType.text,
                          onChanged: (value) =>
                              setSheet(() => customDistances = value),
                        ),
                        const SizedBox(height: 8),
                      ],
                      btn(
                        Icons.add_location_alt,
                        'Add local test $_testCategory incident(s)',
                        !_simulating ||
                                RouteDemoPolicy.parseDistances(
                                      distanceChoice == 'custom'
                                          ? customDistances
                                          : distanceChoice,
                                    ) ==
                                    null
                            ? null
                            : () {
                                final distances =
                                    RouteDemoPolicy.parseDistances(
                                      distanceChoice == 'custom'
                                          ? customDistances
                                          : distanceChoice,
                                    );
                                if (distances == null) {
                                  return;
                                }
                                Navigator.pop(c);
                                unawaited(_addTestIncidentsAhead(distances));
                              },
                      ),
                      btn(
                        _simulating ? Icons.stop : Icons.directions_car,
                        _simulating
                            ? "Stop simulated drive"
                            : "Start simulated drive (40 km/h)",
                        () {
                          if (!_allowRouteTests || !mounted) return;
                          Navigator.pop(c);
                          if (_simulating) {
                            cancelNavigation();
                          } else if (routeOptions.isEmpty) {
                            _mapSnack("First draw a route.");
                          } else {
                            startNavigation(simulate: true);
                          }
                        },
                      ),
                      btn(
                        Icons.check_circle,
                        "Mark my test incidents cleared",
                        () {
                          Navigator.pop(c);
                          _clearMyTestIncidents();
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  void cancelNavigation() {
    testMode = false;
    _navigationGeneration++;
    _resetProposal();
    _localTestIncidents.clear();
    _placeRequest++;
    _rerouting = false;
    _routeRequest++;
    _routeLoading = false;
    final wasSimulation = _simulating;
    _navigationSub?.cancel();
    _navigationSub = null;
    _stopSimulation();
    if (wasSimulation) {
      _locationFresh = false;
      currentPosition = null;
      meMarker = null;
    }
    _hazard = null;
    _ignoredHazards.clear();
    _hazardSearchAttempts.clear();

    searchedMarker = null;

    setState(() {
      isNavigating = false;
      polylines = {};
      routeOptions = [];
      selectedRouteIndex = 0;
      distanceText = "";
      durationText = "";
      destinationLatLng = null;
    });

    _applyIncidentStatus();
    _rebuildAllMarkers();
    if (_usesDashboard) {
      _syncDashboardPosition();
    } else if (wasSimulation) {
      _locationFresh = false;
      currentPosition = null;
      meMarker = null;
      _rebuildAllMarkers();
      _recomputeAreaSafety();
      getCurrentLocation();
    }

    // Back to the map view the user had before the route was drawn.
    final before = _cameraBeforeRoute;
    _cameraBeforeRoute = null;
    if (before != null) {
      mapController?.animateCamera(CameraUpdate.newCameraPosition(before));
    } else if (currentPosition != null) {
      moveCamera(
        LatLng(currentPosition!.latitude, currentPosition!.longitude),
        16,
      );
    }
  }

  // ===============================
  // Emergency SOS
  // ===============================
  Map<String, dynamic>? _nearest(List<dynamic> places) {
    if (currentPosition == null || places.isEmpty) return null;

    Map<String, dynamic>? nearest;
    double bestDistance = double.infinity;

    for (var place in places) {
      final lat = (place["geometry"]["location"]["lat"] as num).toDouble();
      final lng = (place["geometry"]["location"]["lng"] as num).toDouble();
      final distance = Geolocator.distanceBetween(
        currentPosition!.latitude,
        currentPosition!.longitude,
        lat,
        lng,
      );
      if (distance < bestDistance) {
        bestDistance = distance;
        nearest = place;
      }
    }

    return nearest;
  }

  // Old in-map emergency sheet — kept for reference; the SOS button now
  // opens the full Emergency SOS screen.
  // ignore: unused_element
  void _openEmergencySheet() {
    showEmergencySosSheet(
      context: context,
      nearestPolice: _nearest(policePlaces),
      nearestHospital: _nearest(hospitalPlaces),
      nearestFire: _nearest(firePlaces),
      onNavigateTo: (place) async {
        Navigator.pop(context);
        final lat = (place["geometry"]["location"]["lat"] as num).toDouble();
        final lng = (place["geometry"]["location"]["lng"] as num).toDouble();
        moveCamera(LatLng(lat, lng), 17);
        await getDirections(destinationLat: lat, destinationLng: lng);
      },
      onCall: _callNumber,
      onShareLocation: _shareLocation,
    );
  }

  // Direct call -> returns to the app when the call ends (dialer fallback).
  Future<void> _callNumber(String number) async {
    await PhoneService.call(context, number);
  }

  Future<void> _shareLocation() async {
    if (_simulating || !_locationFresh) {
      _mapSnack('Real GPS is required to share your location.');
      return;
    }
    if (currentPosition == null) return;

    if (!mounted) return;
    Navigator.pop(context);

    // Android share sheet: WhatsApp, SMS, Gmail... (copies if unavailable)
    await ShareService.shareText(
      context,
      ShareService.locationMessage(
        currentPosition!.latitude,
        currentPosition!.longitude,
      ),
      title: "Share your location via",
    );
  }

  // ===============================
  // Legend highlight — tap an item in the ≡ legend drawer
  // ===============================
  Map<String, int> get _legendCounts {
    final counts = <String, int>{
      "Police Station": policePlaces.length,
      "Hospital": hospitalPlaces.length,
      "Fire Station": firePlaces.length,
    };
    for (final t in _incidentTypes) {
      counts[t] = incidents
          .where(
            (i) =>
                i.category == t && SafetyScoreService.isPublicStatus(i.status),
          )
          .length;
    }
    return counts;
  }

  Color _colorFor(String item) {
    switch (item) {
      case "Police Station":
        return Colors.lightBlueAccent;
      case "Hospital":
        return Colors.pinkAccent;
      case "Fire Station":
        return Colors.orangeAccent;
      case "Accident":
        return Colors.redAccent;
      case "Fire":
        return Colors.deepOrangeAccent;
      case "Road Damage":
        return Colors.amber;
      case "Fight":
        return Colors.orange;
      case "Harassment":
        return Colors.pinkAccent;
    }
    return Colors.redAccent;
  }

  List<LatLng> _pointsFor(String item) {
    List<dynamic>? places;
    if (item == "Police Station") places = policePlaces;
    if (item == "Hospital") places = hospitalPlaces;
    if (item == "Fire Station") places = firePlaces;
    if (places != null) {
      return places
          .map(
            (p) => LatLng(
              (p["geometry"]["location"]["lat"] as num).toDouble(),
              (p["geometry"]["location"]["lng"] as num).toDouble(),
            ),
          )
          .toList();
    }
    return incidents
        .where(
          (i) =>
              i.category == item && SafetyScoreService.isPublicStatus(i.status),
        )
        .map((i) => LatLng(i.latitude, i.longitude))
        .toList();
  }

  void _onLegendSelect(String item) {
    _scaffoldKey.currentState?.closeEndDrawer();

    final points = _pointsFor(item);
    if (points.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("No $item found nearby")));
      return;
    }

    setState(() {
      _highlight = item;
      _highlightPoints = points;
      _highlightColor = _colorFor(item);
      // Incident types also filter the incident markers.
      selectedFilter = _incidentTypes.contains(item) ? item : "All";
    });
    _refreshFilteredMarkers();
    _fitToPoints(points);

    _updateHighlightCircles();
  }

  void _clearHighlight() {
    setState(() {
      _highlight = null;
      _highlightPoints = [];
      _highlightCircles = {};
      selectedFilter = "All";
    });
    _refreshFilteredMarkers();
  }

  void _refreshFilteredMarkers() {
    incidentMarkers = {};
    placeMarkers = {};
    _rebuildAllMarkers();
    unawaited(_rebuildIncidentMarkers());
    unawaited(_rebuildPlaceMarkers());
  }

  void _fitToPoints(List<LatLng> points) {
    if (mapController == null || points.isEmpty) return;
    if (points.length == 1) {
      mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(points.first, 16),
      );
      return;
    }
    double minLat = 90, maxLat = -90, minLng = 180, maxLng = -180;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat - 0.002, minLng - 0.002),
          northeast: LatLng(maxLat + 0.002, maxLng + 0.002),
        ),
        90,
      ),
    );
  }

  // Static highlights avoid continuous platform-view redraws.
  void _updateHighlightCircles() {
    if (!mounted || _highlight == null) return;
    final radius = 55 * math.pow(2, 16 - currentZoom.clamp(10, 19)).toDouble();
    setState(
      () => _highlightCircles = {
        for (int i = 0; i < _highlightPoints.length; i++)
          Circle(
            circleId: CircleId('highlight_$i'),
            center: _highlightPoints[i],
            radius: radius,
            fillColor: _highlightColor.withValues(alpha: 0.16),
            strokeColor: _highlightColor,
            strokeWidth: 2,
          ),
      },
    );
  }

  // ===============================
  // BUILD
  // ===============================
  Widget _mapControl({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? background,
    Color? foreground,
  }) {
    return Material(
      color: background ?? _mapSurface,
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(15),
      child: SizedBox(
        width: 48,
        height: 48,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          icon: Icon(icon, color: foreground ?? _mapInk, size: 24),
        ),
      ),
    );
  }

  Widget _mapNotice(
    String title,
    String subtitle, {
    String? score,
    IconData icon = Icons.info_outline,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: _mapSurface,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: _mapColors.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            padding: const EdgeInsets.all(4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xffFEF3C7),
              borderRadius: BorderRadius.circular(14),
            ),
            child: score == null
                ? Icon(icon, color: const Color(0xff92400E))
                : Text(
                    score,
                    style: const TextStyle(
                      color: Color(0xff92400E),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: _mapInk,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(color: _mapMuted, fontSize: 11, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapSafetyOverlay() {
    if (!_reportsReady && (routeOptions.isNotEmpty || !_usesDashboard)) {
      return _mapNotice(
        widget.samplePreview ? 'Combined data unavailable' : 'Live safety data unavailable',
        'Waiting for current incident reports.',
        icon: Icons.cloud_off_outlined,
      );
    }

    if (routeOptions.isNotEmpty) {
      final route = routeOptions[selectedRouteIndex];

      if (route.safety.activeHazardCount > 0) {
        return InkWell(
          onTap: _showRouteChooser,
          child: _mapNotice(
            'Active hazard on route',
            '${route.safety.activeHazardCount} known active report(s) in the 80 m corridor. Check alternatives.',
            icon: Icons.warning_amber_rounded,
            score: '${route.safety.score}',
          ),
        );
      }

      if (!_clearanceAvailable) {
        return InkWell(
          onTap: _showRouteChooser,
          child: _mapNotice(
            'Estimated route safety',
            'Clearance unavailable. ${route.safety.incidentsNearRoute} incident(s) near route.',
            score: '${route.safety.score}',
          ),
        );
      }

      return SafetyScoreCard(
        title: 'Route Safety',
        score: route.safety.score,
        level: route.safety.level,
        subtitle: '${route.safety.incidentsNearRoute} incident(s) near route',
        onTap: _showRouteChooser,
      );
    }

    final result = _usesDashboard ? widget.dashboardSafety : areaSafety;
    final position = _usesDashboard
        ? widget.dashboardPosition
        : currentPosition;
    final clearance = _usesDashboard
        ? widget.dashboardClearanceAvailable
        : _clearanceAvailable;

    if (result == null ||
        (!widget.samplePreview &&
            (position == null ||
                DateTime.now().difference(position.timestamp) >
                    const Duration(minutes: 5)))) {
      return _mapNotice(
        'Area safety unavailable',
        widget.samplePreview || (_usesDashboard && widget.dashboardLocationFresh)
            ? 'Waiting for confirmed incident reports.'
            : 'Refresh your GPS location to calculate a score.',
        icon: Icons.location_searching,
      );
    }

    if (!clearance) {
      return InkWell(
        onTap: () => showSafetyDetailsSheet(
          context: context,
          title: 'Estimated safety · clearance unavailable',
          result: result,
        ),
        child: _mapNotice(
          'Estimated area safety',
          '${result.incidentCount} incidents within 1 km · clearance unavailable',
          score: '${result.score}',
        ),
      );
    }

    return SafetyScoreCard(
      title: widget.samplePreview ? 'Combined demo score' : 'Area Safety',
      score: result.score,
      level: result.level,
      subtitle: '${result.incidentCount} incident(s) within 1 km',
      onTap: () => showSafetyDetailsSheet(
        context: context,
        title: widget.samplePreview ? 'Combined demo score' : 'Safety around you',
        result: result,
      ),
    );
  }

  Widget _mapHighlightBanner() {
    return Material(
      color: _mapNavy,
      elevation: 3,
      borderRadius: BorderRadius.circular(15),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 5, 4, 5),
        child: Row(
          children: [
            Icon(Icons.radar, color: _highlightColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Showing ${_highlightPoints.length} $_highlight',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () => _fitToPoints(_highlightPoints),
              child: const Text(
                'Zoom',
                style: TextStyle(color: Color(0xff93C5FD)),
              ),
            ),
            IconButton(
              tooltip: 'Clear highlight',
              onPressed: _clearHighlight,
              icon: const Icon(Icons.close, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mapSearchPanel() {
    final query = searchController.text.trim();

    return Material(
      color: _mapSurface,
      elevation: 3,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
            child: TextField(
              controller: searchController,
              focusNode: _searchFocus,
              textInputAction: TextInputAction.search,
              style: TextStyle(color: _mapInk, fontSize: 15),
              onChanged: (value) => searchLocation(value),
              onSubmitted: (value) => searchLocation(value, immediate: true),
              decoration: InputDecoration(
                hintText: 'Search anywhere',
                hintStyle: TextStyle(color: _mapMuted, fontSize: 14),
                prefixIcon: Icon(Icons.search_rounded, color: _mapActionInk),
                suffixIcon: _searchActive
                    ? IconButton(
                        tooltip: 'Close search',
                        onPressed: _closeMapSearch,
                        icon: Icon(Icons.close_rounded, color: _mapMuted),
                      )
                    : null,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          if (_searchActive) ...[
            const Divider(height: 1),
            if (searching)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Row(
                  children: [
                    SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 12),
                    Expanded(child: Text('Searching places...')),
                  ],
                ),
              )
            else if (query.length < 2)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('Enter at least 2 characters to search.'),
              )
            else if (_searchError != null || searchResults.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _searchError ??
                            'No places returned. Try another name or retry.',
                        style: TextStyle(color: _mapMuted),
                      ),
                    ),
                    TextButton(
                      onPressed: () => searchLocation(query, immediate: true),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else
              for (final item
                  in searchResults.whereType<Map<String, dynamic>>().take(8))
                ListTile(
                  leading: Icon(Icons.place_outlined, color: _mapActionInk),
                  title: Text(
                    (item['description'] ?? 'Location').toString(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _mapInk, fontSize: 14),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _onSearchResultTap(item),
                ),
          ],
        ],
      ),
    );
  }

  void _startHeatmapTimer() {
    _heatmapTimer?.cancel();
    _heatmapTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && widget.active && _showHeatmap) _refreshHeatmap();
    });
  }

  void _setHeatmap(bool value) {
    if (!mounted || value == _heatmapMode) return;
    if (!_canChangeLayer) {
      _mapSnack(
        'Finish or cancel the current route before switching map views.',
      );
      return;
    }
    _placeRequest++;
    _closeMapSearch();
    setState(() {
      _heatmapMode = value;
    });
    if (value) {
      AnalyticsService.log(AnalyticsEvent.heatmapViewed);
      _startHeatmapTimer();
      _refreshHeatmap();
      _fitHeatZones();
    } else {
      _heatmapTimer?.cancel();
      _heatmapTimer = null;
      unawaited(_rebuildIncidentMarkers());
      unawaited(_rebuildPlaceMarkers());
    }
  }

  void _refreshHeatmap() {
    if (!mounted || !_heatmapMode) return;
    final finish = PerformanceService.begin(
      PerformanceOperation.heatmapLoading,
    );
    try {
      final now = DateTime.now();
      // Like the former heatmap feed, only confirmed public reports count.
      final source = _clearanceAvailable
          ? IncidentStatusService.applyStatus(_rawIncidents, _votes)
          : _rawIncidents;
      final zones = _reportsReady
          ? HeatmapZoneService.build(
              incidents: source,
              now: now,
              category: _heatCategory,
              days: _heatDays,
              anchor: _heatAnchor,
              radius: _heatRadius,
              majorOnly: _heatMajorOnly,
            )
          : const HeatmapZones([], 0, 0);
      final firstZones = _heatZones.visible.isEmpty && zones.visible.isNotEmpty;
      setState(() => _heatZones = zones);
      if (firstZones && _heatAnchor == null && widget.active) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.active && _showHeatmap) _fitHeatZones();
        });
      }
    } finally {
      finish();
    }
  }

  Future<void> _retryHeatReports() async {
    if (!_showHeatmap || !_canChangeLayer) return;
    setState(() {
      _heatmapRetrying = true;
      _reportsReady = false;
      _heatZones = const HeatmapZones([], 0, 0);
    });
    try {
      await _incidentSub?.cancel();
      await _votesSub?.cancel();
      if (!mounted) return;
      _votes = {};
      _clearanceAvailable = false;
      _listenIncidents();
    } finally {
      if (mounted) setState(() => _heatmapRetrying = false);
    }
  }

  Color _heatColor(int score) => score >= 85
      ? const Color(0xff16A34A)
      : score >= 70
      ? const Color(0xffD4A017)
      : score >= 40
      ? const Color(0xffEA580C)
      : const Color(0xffDC2626);

  String _heatLabel(int score) => score >= 85
      ? 'Low'
      : score >= 70
      ? 'Medium'
      : score >= 40
      ? 'Medium-high'
      : 'High';

  static const double _heatPinZoom = 13;

  double _heatHue(int score) => score >= 85
      ? BitmapDescriptor.hueGreen
      : score >= 70
      ? BitmapDescriptor.hueYellow
      : score >= 40
      ? BitmapDescriptor.hueOrange
      : BitmapDescriptor.hueRed;

  Set<Marker> get _heatmapMarkers => {
    if (_reportsReady && currentZoom < _heatPinZoom)
      for (final z in _heatZones.visible)
        Marker(
          markerId: MarkerId('heat_zone_${z.id}'),
          position: z.center,
          icon: BitmapDescriptor.defaultMarkerWithHue(_heatHue(z.result.score)),
          consumeTapEvents: true,
          onTap: () => _heatZoneDetails(z),
        ),
    if (meMarker != null) meMarker!,
    if (_heatAnchor != null && _heatRadius != null)
      Marker(
        markerId: const MarkerId('heat_area'),
        position: _heatAnchor!,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        infoWindow: InfoWindow(title: _heatAnchorName),
      ),
  };

  Set<Circle> get _heatmapCircles => {
    if (_reportsReady)
      for (final z in _heatZones.visible) ...[
        Circle(
          circleId: CircleId('heat_outer_${z.id}'),
          center: z.center,
          radius: HeatmapZoneService.zoneRadius,
          fillColor: _heatColor(z.result.score).withValues(alpha: .18),
          strokeColor: _heatColor(z.result.score).withValues(alpha: .90),
          strokeWidth: 2,
        ),
        Circle(
          circleId: CircleId('heat_inner_${z.id}'),
          center: z.center,
          radius: 350,
          zIndex: 2,
          strokeWidth: 3,
          consumeTapEvents: true,
          fillColor: _heatColor(z.result.score).withValues(alpha: .45),
          strokeColor: _heatColor(z.result.score),
          onTap: () => _heatZoneDetails(z),
        ),
      ],
  };

  void _selectHeatArea(LatLng point, String name) {
    if (!_showHeatmap) return;
    setState(() {
      _heatAnchor = point;
      _heatAnchorName = name;
      _heatRadius ??= 3000;
    });
    _refreshHeatmap();
    moveCamera(point, 13);
  }

  void _fitHeatZones() {
    final map = mapController;
    if (map == null) return;
    final points = _heatZones.visible.map((z) => z.center).toList();
    if (points.isEmpty) {
      if (_heatAnchor != null) moveCamera(_heatAnchor!, 13);
      return;
    }
    if (points.length == 1) {
      moveCamera(points.first, 14);
      return;
    }
    var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
    for (final p in points) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }
    if (maxLng - minLng > 180) {
      moveCamera(points.first, 5);
      return;
    }
    unawaited(
      map
          .animateCamera(
            CameraUpdate.newLatLngBounds(
              LatLngBounds(
                southwest: LatLng(
                  math.max(-90.0, minLat - .01),
                  math.max(-180.0, minLng - .01),
                ),
                northeast: LatLng(
                  math.min(90.0, maxLat + .01),
                  math.min(180.0, maxLng + .01),
                ),
              ),
              42,
            ),
          )
          .catchError((Object _) {}),
    );
  }

  Widget _layerSelector() => DropdownButton<bool>(
    value: _heatmapMode,
    isExpanded: true,
    items: [
      DropdownMenuItem(
        value: false,
        child: Text(widget.samplePreview ? 'Demo incidents & routes' : 'Live incidents & safe routes'),
      ),
      const DropdownMenuItem(value: true, child: Text('Risk heatmap')),
    ],
    selectedItemBuilder: (_) => [
      Align(
        alignment: Alignment.centerLeft,
        child: Text(widget.samplePreview ? 'Combined map' : 'Live map', maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: Text(
          'Risk heatmap',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
    onChanged: _canChangeLayer
        ? (value) {
            if (value != null) _setHeatmap(value);
          }
        : null,
  );

  void _showHeatFilters() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, updateSheet) {
          void update(VoidCallback change) {
            if (!mounted || !_showHeatmap) return;
            setState(change);
            _refreshHeatmap();
            updateSheet(() {});
          }

          return SafeArea(
            child: FractionallySizedBox(
              heightFactor: .72,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                children: [
                  Text(
                    'Heatmap filters',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Text(_heatAnchorName),
                  const SizedBox(height: 12),
                  const Text('Incident category'),
                  DropdownButton<String>(
                    value: _heatCategory,
                    isExpanded: true,
                    items: [
                      for (final c in ['All', ...SafetyScoreService.categories])
                        DropdownMenuItem(value: c, child: Text(c)),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        update(() => _heatCategory = v);
                      }
                    },
                  ),
                  const Text('Date range'),
                  DropdownButton<int>(
                    value: _heatDays,
                    isExpanded: true,
                    items: [
                      for (final d in [1, 7, 30, 90])
                        DropdownMenuItem(
                          value: d,
                          child: Text('Last $d day(s)'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        update(() => _heatDays = v);
                      }
                    },
                  ),
                  const Text('Area radius'),
                  DropdownButton<double>(
                    value: _heatRadius ?? 0.0,
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                        value: 0.0,
                        child: Text('All areas'),
                      ),
                      for (final km in [1, 3, 5, 10])
                        DropdownMenuItem(
                          value: km * 1000.0,
                          child: Text('$km km'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      if (v > 0 && _heatAnchor == null) {
                        Navigator.pop(sheetContext);
                        _mapSnack('Search or tap an area first.');
                        return;
                      }
                      update(() {
                        _heatRadius = v == 0 ? null : v;
                        if (v == 0) {
                          _heatAnchor = null;
                          _heatAnchorName = 'All reported areas';
                        }
                      });
                    },
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Major risk zones only'),
                    value: _heatMajorOnly,
                    onChanged: (v) => update(() => _heatMajorOnly = v),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _heatmapPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        children: [
          Expanded(child: _layerSelector()),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: _showHeatFilters,
            icon: const Icon(Icons.tune, size: 18),
            label: const Text('Filters'),
          ),
        ],
      ),
      SafetyMapSearch(onSelected: _selectHeatArea),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          '$_heatAnchorName · $_heatCategory · ${_heatDays}d${_heatMajorOnly ? ' · Major only' : ''}',
          style: TextStyle(color: _mapMuted, fontSize: 12),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );

  Widget _heatmapBottom() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      if (!_reportsReady) ...[
        const Text(
          'Confirmed incident reports unavailable. No risk estimate yet.',
        ),
        TextButton(
          onPressed: _heatmapRetrying ? null : _retryHeatReports,
          child: const Text('Retry reports'),
        ),
      ] else ...[
        Text(
          _heatZones.visible.isEmpty
              ? (_heatZones.matchingReports == 0
                    ? 'No matching reported incidents.'
                    : 'No major zones in this selection.')
              : '${_heatZones.visible.length} of ${_heatZones.totalZones} zones · ${_heatZones.matchingReports} matching reports',
          style: TextStyle(color: _mapInk, fontWeight: FontWeight.w700),
        ),
        Text(
          _clearanceAvailable
              ? 'Reported risk only · 700 m overall zone scores'
              : 'Clearance unavailable · zones are provisional estimates.',
          style: TextStyle(color: _mapMuted, fontSize: 12),
        ),
      ],
      Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_reportsReady && _heatZones.visible.isNotEmpty)
            TextButton(
              onPressed: _showHeatZoneList,
              child: const Text('Risk zones'),
            ),
          TextButton(onPressed: _fitHeatZones, child: const Text('Fit zones')),
          if (!widget.samplePreview)
          TextButton(
            onPressed: () async {
              await getCurrentLocation(userInitiated: true);
              if (!mounted || !_showHeatmap) return;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_showHeatmap || !widget.active) return;
                final p = currentPosition;
                if (p != null &&
                    _locationFresh &&
                    DateTime.now().difference(p.timestamp) <=
                        const Duration(minutes: 5)) {
                  _selectHeatArea(
                    LatLng(p.latitude, p.longitude),
                    'Your current area',
                  );
                } else {
                  _mapSnack(
                    'Fresh GPS location unavailable. Search an area instead.',
                  );
                }
              });
            },
            child: const Text('My area'),
          ),
          if (!_usesDashboard && !widget.samplePreview)
            _mapControl(
              icon: Icons.sos_rounded,
              tooltip: 'Emergency SOS',
              background: const Color(0xffDC2626),
              foreground: Colors.white,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SosScreen()),
              ),
            ),
        ],
      ),
    ],
  );

  Future<void> _showHeatZoneList() async {
    if (!_reportsReady) return;
    final selected = await showModalBottomSheet<HeatmapZone>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .7,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Reported risk zones',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              for (final z in _heatZones.visible)
                ListTile(
                  title: Text(z.name),
                  subtitle: Text(
                    '${_clearanceAvailable ? _heatLabel(z.result.score) : 'Estimated'} · ${z.reports.length} reports',
                  ),
                  trailing: Text('${z.result.score}/100'),
                  onTap: () => Navigator.pop(sheetContext, z),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null || !_showHeatmap || !_reportsReady) return;
    final matches = _heatZones.visible.where((z) => z.id == selected.id);
    if (matches.isEmpty) return;
    moveCamera(matches.first.center, 14.5);
    _heatZoneDetails(matches.first);
  }

  void _heatZoneDetails(HeatmapZone zone) {
    if (!_showHeatmap || !_reportsReady) return;
    final recent = [...zone.reports]
      ..sort(
        (a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
    _heatSheet(zone.name, [
      Text(
        '${zone.result.score}/100 · ${_clearanceAvailable ? _heatLabel(zone.result.score) : 'Estimated'}',
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
      ),
      Text('${zone.result.incidentCount} distinct incidents within 700 m'),
      if (!_clearanceAvailable)
        const Text('Clearance unavailable; this score is provisional.'),
      const SizedBox(height: 12),
      const Text(
        'Overall category breakdown',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      for (final e in zone.result.categoryCounts.entries)
        ListTile(title: Text(e.key), trailing: Text('${e.value}')),
      const Divider(),
      Text('Latest matching reports (${recent.length})'),
      for (final i in recent.take(5))
        ListTile(
          title: Text(i.category),
          subtitle: Text(
            '${i.resolved ? 'Cleared / ended' : i.status} · ${i.description}',
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      const Text('Report-based estimate, not a guarantee of safety.'),
      const SizedBox(height: 12),
      FilledButton(
        onPressed: () {
          Navigator.of(context).pop();
          _setHeatmap(false);
          if (!_heatmapMode) {
            moveCamera(zone.center, 16);
            _showLocationSheet(zone.center, zone.name, 'Reported risk zone');
          }
        },
        child: const Text('Open incident map / directions'),
      ),
    ]);
  }

  void _showHeatLegend() => _heatSheet('Reported risk levels', [
    for (final score in [85, 70, 40, 0])
      ListTile(
        leading: CircleAvatar(radius: 10, backgroundColor: _heatColor(score)),
        title: Text(_heatLabel(score)),
        trailing: Text(
          score == 85
              ? '85–100'
              : score == 70
              ? '70–84'
              : score == 40
              ? '40–69'
              : '0–39',
        ),
      ),
    const Text(
      'Each zone uses the overall safety score within 700 m. Filters select displayed zones, not the overall risk calculation. Up to 15 highest-risk matching zones are displayed.',
    ),
    const SizedBox(height: 8),
    const Text(
      'At low zoom, colored pins mark zone centers. Tap a pin or inner circle for details. The circles keep their original geographic radii.',
    ),
    const SizedBox(height: 8),
    const Text('Reported risk is not a prediction or a guarantee of safety.'),
  ]);

  void _heatSheet(String title, List<Widget> children) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: FractionallySizedBox(
          heightFactor: .75,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      ),
    );
  }

  Widget _mapTopPanel() {
    final counts = _legendCounts;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_searchActive && MediaQuery.viewInsetsOf(context).bottom == 0)
          Row(
            children: [
              Expanded(child: _layerSelector()),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButton<String>(
                  value: selectedFilter,
                  isExpanded: true,
                  items: [
                    for (final filter in ['All', ..._incidentTypes])
                      DropdownMenuItem(
                        value: filter,
                        child: Text(
                          filter == 'All'
                              ? 'All incidents'
                              : '$filter ${counts[filter] ?? 0}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (filter) {
                    if (filter == null) return;
                    setState(() {
                      selectedFilter = filter;
                      _highlight = null;
                      _highlightPoints = [];
                      _highlightCircles = {};
                    });
                    _refreshFilteredMarkers();
                  },
                ),
              ),
            ],
          ),
        _mapSearchPanel(),
        if (widget.samplePreview && !_searchActive &&
            MediaQuery.viewInsetsOf(context).bottom == 0 &&
            routeOptions.isEmpty)
          TextButton.icon(
            onPressed: _routeLoading || !_reportsReady
                ? null
                : () => unawaited(getDirections(
                    destinationLat: 34.1728,
                    destinationLng: 73.2267,
                  )),
            icon: const Icon(Icons.alt_route),
            label: const Text('Compare COMSATS → Supply routes'),
          ),
        if (!_searchActive && MediaQuery.viewInsetsOf(context).bottom == 0) ...[
          const SizedBox(height: 4),
          _mapSafetyOverlay(),
          if (_highlight != null) ...[
            const SizedBox(height: 6),
            _mapHighlightBanner(),
          ],
        ],
      ],
    );
  }

  Widget _mapBottomControls() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_routeLoading) const LinearProgressIndicator(minHeight: 3),
        if (routeOptions.isNotEmpty) ...[
          Row(
            children: [
              Icon(Icons.alt_route, color: _mapActionInk, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      durationText,
                      style: TextStyle(
                        color: _mapInk,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '$distanceText · ${routeOptions.length} route option(s)',
                      style: TextStyle(color: _mapMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _showRouteChooser,
                child: const Text('Routes'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: cancelNavigation,
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _routeLoading || widget.samplePreview
                      ? null
                      : startNavigation,
                  icon: const Icon(Icons.navigation_outlined),
                  label: Text(widget.samplePreview ? 'Preview only' : 'Start'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            _mapControl(
              icon: Icons.my_location_rounded,
              tooltip: widget.samplePreview ? 'Return to sample area' : 'Refresh current location',
              foreground: _mapColors.primary,
              onTap: () => unawaited(getCurrentLocation(userInitiated: true)),
            ),
            PopupMenuButton<String>(
              tooltip: 'Map options',
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 10, vertical: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [Text('Map options'), Icon(Icons.expand_more)],
                ),
              ),
              onSelected: (value) {
                switch (value) {
                  case 'traffic':
                    setState(() => showTraffic = !showTraffic);
                    break;
                  case 'places':
                    setState(() {
                      _showEmergencyPlaces = !_showEmergencyPlaces;
                      if (!_showEmergencyPlaces &&
                          !_incidentTypes.contains(_highlight)) {
                        _highlight = null;
                        _highlightPoints = [];
                        _highlightCircles = {};
                      }
                    });
                    placeMarkers = {};
                    _rebuildAllMarkers();
                    unawaited(_rebuildPlaceMarkers());
                    if (_showEmergencyPlaces) unawaited(loadNearbyPlaces());
                    break;
                  case 'reload':
                    placesLoaded = false;
                    unawaited(loadNearbyPlaces());
                    break;
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'traffic',
                  child: Text(showTraffic ? 'Hide traffic' : 'Show traffic'),
                ),
                PopupMenuItem(
                  value: 'places',
                  child: Text(
                    _showEmergencyPlaces
                        ? 'Hide nearby help'
                        : 'Show nearby help',
                  ),
                ),
                const PopupMenuItem(
                  value: 'reload',
                  child: Text('Reload nearby help'),
                ),
              ],
            ),
            if (!_usesDashboard && !widget.samplePreview)
              _mapControl(
                icon: Icons.sos_rounded,
                tooltip: 'Emergency SOS',
                background: const Color(0xffDC2626),
                foreground: Colors.white,
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SosScreen()),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _navigationBar() {
    final me = currentPosition;
    final current = routeOptions.isEmpty
        ? null
        : routeOptions[selectedRouteIndex];
    final pts = current == null ? <List<double>>[] : _optionPoints(current);
    final projection = me == null
        ? null
        : RouteGuard.project(pts, _positionPoint(me));
    final total = RouteGuard.length(pts);
    final progressAvailable =
        _navigationFixUsable &&
        projection != null &&
        projection.sideMeters <= RouteGuard.offRouteMeters &&
        total > 0;
    final remaining = progressAvailable
        ? math.max(0.0, total - projection.alongMeters)
        : total;
    final mins = current == null || total <= 0
        ? 0
        : (current.durationSeconds * remaining / total / 60).ceil();
    final remainingText = remaining >= 1000
        ? '${(remaining / 1000).toStringAsFixed(1)} km'
        : '${remaining.round()} m';
    final remainingSafety =
        current == null || me == null || !_reportsReady || !progressAvailable
        ? null
        : _scoreRoute(
            points: RouteGuard.remainingRoute(pts, _positionPoint(me)),
            incidents: incidents,
          );
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 6, 6),
      decoration: BoxDecoration(
        color: _mapSurface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(blurRadius: 12, color: Colors.black26)],
      ),
      child: Row(
        children: [
          Icon(
            Icons.navigation,
            color: _darkMap ? const Color(0xff86EFAC) : const Color(0xff166534),
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  !_navigationFixUsable
                      ? 'GPS unavailable'
                      : progressAvailable
                      ? '~$mins min left'
                      : durationText,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  current == null
                      ? distanceText
                      : "${progressAvailable ? '$remainingText left' : distanceText} · ${remainingSafety == null ? 'Remaining risk unavailable' : 'Estimated ${remainingSafety.score}/100'}"
                            "${_simulating ? ' · SIMULATION (local hazards only)' : ''}",
                  style: TextStyle(color: _mapMuted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: "Change route",
            onPressed: routeOptions.isEmpty ? null : _showRouteChooser,
            icon: Icon(Icons.alt_route, color: _mapColors.primary),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: cancelNavigation,
            icon: const Icon(Icons.close),
            label: const Text(
              "End",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  String _detourEstimate(_RouteOption alternative) {
    final position = currentPosition;
    if (position == null || routeOptions.isEmpty) {
      return 'Remaining ETA unavailable.';
    }
    final old = routeOptions[selectedRouteIndex];
    final pts = _optionPoints(old);
    final total = RouteGuard.length(pts);
    final projection = RouteGuard.project(pts, _positionPoint(position));
    if (total <= 0 ||
        projection == null ||
        projection.sideMeters > RouteGuard.offRouteMeters) {
      return 'Remaining ETA unavailable.';
    }
    final fraction = ((total - projection.alongMeters) / total).clamp(0.0, 1.0);
    final currentMin = (old.durationSeconds * fraction / 60).ceil();
    final alternativeMin = (alternative.durationSeconds / 60).ceil();
    final delta = alternativeMin - currentMin;
    final comparison = delta > 0
        ? '+$delta min'
        : delta < 0
        ? '${-delta} min less'
        : 'similar ETA';
    return 'Current ~$currentMin min · alternative ~$alternativeMin min ($comparison).';
  }

  Widget _hazardBanner() {
    final h = _hazard;
    final proposal = _proposalUsable ? _proposedRoute : null;
    final menuCandidates = List<_RouteOption>.of(_proposalOptions);
    final me = currentPosition;
    final clearCount = me == null
        ? 0
        : _proposalOptions
              .where(
                (r) => _candidateUsable(r) && _candidateHazards(r, me).isEmpty,
              )
              .length;
    final message = proposal == null
        ? _proposalMessage
        : clearCount == 0
        ? 'No hazard-free candidate found. All displayed routes have known risk.'
        : '$clearCount candidate(s) avoid known active reports. Choose a route.';
    return Material(
      color: _mapSurface,
      elevation: 3,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: _darkMap
                      ? const Color(0xffFCA5A5)
                      : const Color(0xffB91C1C),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    h == null
                        ? 'Recalculating route'
                        : RouteDemoPolicy.hazardLabel(
                            h.incident,
                            h.metersAhead,
                          ),
                    style: TextStyle(
                      color: _mapInk,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_rerouting || _findingAlternative) ...[
              const LinearProgressIndicator(minHeight: 3),
              const SizedBox(height: 6),
              Text(
                _simulating
                    ? 'Finding alternatives… simulation paused.'
                    : 'Finding alternatives from your position…',
                style: TextStyle(color: _mapMuted, fontSize: 12),
              ),
            ] else if (!_navigationFixUsable || !_reportsReady)
              Text(
                'Live GPS or report data unavailable. Route changes cannot be verified.',
                style: TextStyle(color: _mapMuted, fontSize: 12),
              )
            else ...[
              Text(
                message ?? 'Find alternatives from your current position.',
                style: TextStyle(
                  color: _mapInk,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (proposal != null && me != null) ...[
                const SizedBox(height: 4),
                PopupMenuButton<int>(
                  tooltip: 'Choose alternative route',
                  initialValue: _previewIndex,
                  onSelected: (i) {
                    if (!mounted) return;
                    if (i >= _proposalOptions.length ||
                        i >= menuCandidates.length ||
                        !identical(_proposalOptions[i], menuCandidates[i])) {
                      _mapSnack(
                        'Route choices changed. Open the alternatives again.',
                      );
                      return;
                    }
                    _previewAlternative(i);
                  },
                  itemBuilder: (_) => [
                    for (int i = 0; i < menuCandidates.length; i++)
                      if (_candidateUsable(menuCandidates[i]))
                        PopupMenuItem<int>(
                          value: i,
                          child: Text(
                            'Route ${i + 1} · ${menuCandidates[i].durationText} · ${_candidateHazards(menuCandidates[i], me).isEmpty ? "No known active reports" : "Active reports"}',
                          ),
                        ),
                  ],
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _mapColors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.alt_route, size: 20, color: _mapActionInk),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Route ${_previewIndex + 1} · ${proposal.durationText}',
                            style: TextStyle(
                              color: _mapInk,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const Icon(Icons.expand_more),
                      ],
                    ),
                  ),
                ),
                Text(
                  '${proposal.distanceText} · Estimated ${_scoreRoute(points: RouteGuard.remainingRoute(_optionPoints(proposal), _positionPoint(me)), incidents: incidents).score}/100 · ${_candidateHazards(proposal, me).length} active report(s)',
                  style: TextStyle(
                    color: _candidateHazards(proposal, me).isEmpty
                        ? (_darkMap
                              ? const Color(0xff86EFAC)
                              : const Color(0xff166534))
                        : (_darkMap
                              ? const Color(0xffFCD34D)
                              : const Color(0xff92400E)),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  'Estimated risk only · not a safety guarantee.',
                  style: TextStyle(color: _mapMuted, fontSize: 11),
                ),
              ],
              if (_simulating && _reviewPending && proposal == null)
                Text(
                  'Simulation paused. Retry or explicitly keep the route.',
                  style: TextStyle(color: _mapMuted, fontSize: 11),
                ),
            ],
            if (h != null && !_rerouting)
              Wrap(
                spacing: 6,
                alignment: WrapAlignment.end,
                children: [
                  TextButton(
                    onPressed: _ignoreHazard,
                    child: const Text('Keep route'),
                  ),
                  if (proposal != null)
                    TextButton(
                      onPressed: () => _heatSheet('Alternative route details', [
                        Text(
                          'Route ${_previewIndex + 1} · ${proposal.durationText} · ${proposal.distanceText}',
                        ),
                        Text(_detourEstimate(proposal)),
                        const SizedBox(height: 8),
                        const Text(
                          'Red: current route. Green: no known active reports. Amber: active reports.',
                        ),
                        const Text(
                          'ETA at calculation. Report-based risk is not a safety guarantee.',
                        ),
                      ]),
                      child: const Text('Details'),
                    ),
                  if (proposal != null)
                    TextButton(
                      onPressed: _findingAlternative || _confirmingRisk
                          ? null
                          : () {
                              unawaited(_prepareAlternative());
                            },
                      child: const Text('Refresh'),
                    ),
                  FilledButton.icon(
                    onPressed:
                        !_reportsReady ||
                            !_navigationFixUsable ||
                            _findingAlternative ||
                            _confirmingRisk
                        ? null
                        : proposal != null
                        ? _acceptAlternative
                        : () {
                            unawaited(_prepareAlternative());
                          },
                    icon: const Icon(Icons.alt_route),
                    label: Text(
                      proposal != null
                          ? 'Use route ${_previewIndex + 1}'
                          : 'Find alternative',
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.transparent,
      endDrawer: _showHeatmap
          ? null
          : LegendDrawer(
              onSelect: _onLegendSelect,
              selected: _highlight,
              counts: _legendCounts,
              darkMode: _darkMap,
              placesReady: placesLoaded,
              reportsReady: _reportsReady,
            ),
      appBar: AppBar(
        backgroundColor: _mapSurface,
        foregroundColor: _mapInk,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        systemOverlayStyle: _darkMap
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        toolbarHeight: 52,
        title: Text(
          widget.samplePreview
              ? (_showHeatmap ? 'Combined heatmap' : 'Combined map')
              : (_showHeatmap ? 'Risk heatmap' : 'Explore map'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _mapInk,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          if (_allowRouteTests && !_showHeatmap)
            IconButton(
              tooltip: 'Route Test mode',
              onPressed: _showTestPanel,
              icon: Icon(
                Icons.science_outlined,
                color: testMode || _simulating ? Colors.orange : _mapActionInk,
              ),
            ),
          IconButton(
            tooltip: _darkMap ? 'Light mode' : 'Dark mode',
            onPressed: _toggleMapStyle,
            icon: Icon(
              _darkMap ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
            ),
          ),
          IconButton(
            tooltip: 'Map legend',
            onPressed: _showHeatmap
                ? _showHeatLegend
                : () => _scaffoldKey.currentState?.openEndDrawer(),
            icon: const Icon(Icons.layers_outlined),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Column(
              children: [
                if (widget.samplePreview)
                  const Material(
                    color: Color(0xff854d0e),
                    child: Padding(
                      padding: EdgeInsets.all(7),
                      child: Text('DEMO · Real + sample reports · not for live safety or travel',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
                if (!isNavigating)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: math.max(
                        0.0,
                        constraints.maxHeight *
                            (_searchActive || keyboardOpen ? 0.72 : 0.34),
                      ),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_showHeatmap) _heatmapPanel() else _mapTopPanel(),
                        ],
                      ),
                    ),
                  ),
                if (isNavigating &&
                    (_hazard != null ||
                        _rerouting ||
                        !_reportsReady ||
                        !_clearanceAvailable))
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.36,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_hazard != null || _rerouting) _hazardBanner(),
                          if (!_reportsReady || !_clearanceAvailable)
                            _mapNotice(
                              'Limited safety information',
                              'Route risk is estimated from available reports.',
                            ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  key: const ValueKey('unified-map-surface'),
                  child: GoogleMap(
                    gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                      Factory<OneSequenceGestureRecognizer>(
                        () => EagerGestureRecognizer(),
                      ),
                    },
                    initialCameraPosition: widget.samplePreview
                        ? const CameraPosition(target: _sampleOrigin, zoom: 15)
                        : currentPosition == null
                        ? initialCamera
                        : CameraPosition(
                            target: LatLng(
                              currentPosition!.latitude,
                              currentPosition!.longitude,
                            ),
                            zoom: 16,
                          ),
                    style: _darkMap ? _nightMapStyle : _lightMapStyle,
                    myLocationEnabled: false,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    compassEnabled: true,
                    mapToolbarEnabled: false,
                    trafficEnabled: !_showHeatmap && showTraffic,
                    buildingsEnabled: false,
                    markers: _showHeatmap ? _heatmapMarkers : markers,
                    polylines: _visiblePolylines,
                    circles: _showHeatmap ? _heatmapCircles : _highlightCircles,
                    onMapCreated: (controller) {
                      mapController = controller;
                      if (widget.focusLat != null && widget.focusLng != null) {
                        final target = LatLng(
                          widget.focusLat!,
                          widget.focusLng!,
                        );
                        focusedMarker = Marker(
                          markerId: const MarkerId('focused'),
                          position: target,
                          icon: BitmapDescriptor.defaultMarkerWithHue(
                            BitmapDescriptor.hueRose,
                          ),
                          consumeTapEvents: true,
                          onTap: () => _showLocationSheet(
                            target,
                            widget.focusTitle ?? 'Incident',
                            widget.focusSnippet ?? '',
                          ),
                        );
                        _rebuildAllMarkers();
                        moveCamera(target, 17);
                        if (widget.routeToFocus) {
                          _routeToFocusWhenReady(target);
                        } else {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              _showLocationSheet(
                                target,
                                widget.focusTitle ?? 'Incident',
                                widget.focusSnippet ?? '',
                              );
                            }
                          });
                        }
                      } else if (_showHeatmap) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _showHeatmap) _fitHeatZones();
                        });
                      } else if (currentPosition != null) {
                        moveCamera(
                          LatLng(
                            currentPosition!.latitude,
                            currentPosition!.longitude,
                          ),
                          16,
                        );
                      }
                    },
                    onCameraMove: (position) {
                      _lastCamera = position;
                      final wasVisible = currentZoom >= 15;
                      final hadHeatPins = currentZoom < _heatPinZoom;
                      currentZoom = position.zoom;
                      if (_showHeatmap &&
                          hadHeatPins != (currentZoom < _heatPinZoom)) {
                        setState(() {});
                      }
                      if (wasVisible != (currentZoom >= 15)) {
                        _rebuildPlaceMarkers();
                      }
                    },
                    onCameraIdle: () {
                      if (_showHeatmap) return;
                      _rebuildIncidentMarkers();
                      _rebuildPlaceMarkers();
                      _updateHighlightCircles();
                    },
                    onTap: _showHeatmap
                        ? (p) => _selectHeatArea(p, 'Selected area')
                        : _onMapTap,
                    onLongPress: (p) {
                      if (!_showHeatmap && _allowRouteTests && testMode) {
                        _addTestIncidentAt(p);
                      }
                    },
                  ),
                ),
                if (!keyboardOpen) const GeoapifyAttribution(),
                if (!keyboardOpen && (isNavigating || !_searchActive))
                  Material(
                    color: _mapSurface,
                    elevation: 3,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            constraints.maxHeight *
                            (isNavigating ? 0.24 : 0.26),
                      ),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                        child: isNavigating
                            ? _navigationBar()
                            : _showHeatmap
                            ? _heatmapBottom()
                            : _mapBottomControls(),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
