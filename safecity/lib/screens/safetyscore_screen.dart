import '../widgets/pakistan_map_backdrop.dart';
import '../theme/app_appearance.dart';
// SafeCity - report-based area safety (UC-08).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/incident_model.dart';
import '../services/safety_evidence_feed.dart';
import '../services/sample_incident_data.dart';
import '../services/safety_score_service.dart';
import '../widgets/safety_map_search.dart';
import 'my_reports_screen.dart';

class SafetyScoreScreen extends StatefulWidget {
  const SafetyScoreScreen({super.key, this.samplePreview = false});
  final bool samplePreview;

  @override
  State<SafetyScoreScreen> createState() => _SafetyScoreScreenState();
}

class _SafetyScoreScreenState extends State<SafetyScoreScreen> {
  late final _feed = SafetyEvidenceFeed(samplePreview: widget.samplePreview);
  GoogleMapController? _map;
  bool _mapVisible = false;
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  String? _nightStyle;
  bool _locating = false;
  String? _locationMessage;
  LatLng? _point;
  String _name = 'Select an area';
  double _radius = SafetyScoreService.searchRadiusMeters;
  int _locationRun = 0;
  SafetyResult? _result;
  List<IncidentModel> _nearby = const [];
  static const _default = LatLng(34.1688, 73.2215);

  @override
  void initState() {
    super.initState();
    _feed.addListener(_recompute);
    _feed.start();
    _loadStyle();
    if (widget.samplePreview) {
      _radius = SafetyScoreService.defaultRadiusMeters;
      _select(const LatLng(SampleIncidentData.latitude, SampleIncidentData.longitude),
          'Abbottabad demo area');
    } else {
      _locate();
    }
  }

  Future<void> _loadStyle() async {
    try {
      final s = await rootBundle.loadString(
        'assets/map_styles/night_style.json',
      );
      if (mounted) setState(() => _nightStyle = s);
    } catch (_) {
      // Light map remains available if the style asset cannot be loaded.
    }
  }

  @override
  void dispose() {
    _locationRun++;
    _feed.removeListener(_recompute);
    _feed.dispose();
    super.dispose();
  }

  double get _zoom => _radius <= 1000
      ? 14.2
      : _radius <= 2000
      ? 13.3
      : _radius <= 3000
      ? 12.8
      : 12;
  String get _radiusLabel => SafetyScoreService.formatRadius(_radius);

  Future<void> _move() async {
    final point = _point;
    final map = _map;
    if (point == null || map == null) return;
    try {
      await map.animateCamera(CameraUpdate.newLatLngZoom(point, _zoom));
    } catch (_) {
      // A map may be detached while its camera is moving.
    }
  }

  void _select(LatLng point, String name) {
    _locationRun++;
    setState(() {
      _point = point;
      _name = name;
      _locating = false;
      _locationMessage = null;
    });
    _recompute();
    _move();
  }

  Future<void> _locate() async {
    if (widget.samplePreview) {
      _select(const LatLng(SampleIncidentData.latitude, SampleIncidentData.longitude),
          'Abbottabad demo area');
      return;
    }
    final run = ++_locationRun;
    setState(() {
      _locating = true;
      _locationMessage = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Turn on device location.');
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.denied ||
          p == LocationPermission.deniedForever) {
        throw StateError('Location permission is required.');
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted || run != _locationRun) return;
      _select(LatLng(pos.latitude, pos.longitude), 'Your current area');
    } catch (_) {
      if (!mounted || run != _locationRun) return;
      setState(() {
        _locating = false;
        _locationMessage = 'GPS unavailable. Retry location or search an area.';
      });
    }
  }

  void _recompute() {
    if (!mounted) return;
    final point = _point;
    final result = _feed.reportsReady && point != null
        ? SafetyScoreService.scoreAt(
            lat: point.latitude,
            lng: point.longitude,
            incidents: _feed.incidents,
            radiusMeters: _radius,
            now: _feed.now,
          )
        : null;
    final nearby = _feed.reportsReady && point != null
        ? _feed.incidents
              .where(
                (i) =>
                    SafetyScoreService.distanceMeters(
                      point.latitude,
                      point.longitude,
                      i.latitude,
                      i.longitude,
                    ) <=
                    _radius,
              )
              .toList()
        : <IncidentModel>[];
    setState(() {
      _result = result;
      _nearby = nearby;
    });
  }

  void _setRadius(int km) {
    setState(() => _radius = km * 1000.0);
    _recompute();
    _move();
  }

  double _hue(String category) => switch (category) {
    'Accident' => BitmapDescriptor.hueRed,
    'Fire' => BitmapDescriptor.hueOrange,
    'Fight' => BitmapDescriptor.hueYellow,
    'Harassment' => BitmapDescriptor.hueRose,
    'Road Damage' => BitmapDescriptor.hueGreen,
    _ => BitmapDescriptor.hueViolet,
  };

  ThemeData get _theme => Theme.of(context);

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final result = _result;
        final point = _point;
        final accent = result == null || _feed.estimated
            ? const Color(0xff64748B)
            : result.color;
        final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            elevation: 0,
            systemOverlayStyle: _dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            // Phase 45 polish: explicit title contrast
            title: Text(
              widget.samplePreview ? 'Combined demo score' : 'Safety Score',
              style: TextStyle(
                color: colors.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'How it works',
                onPressed: _criteria,
                icon: const Icon(Icons.info_outline),
              ),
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
            child: Column(
              children: [
                if (widget.samplePreview)
                  const Material(
                    color: Color(0xff854d0e),
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('DEMO · Real + sample reports · not live safety',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white)),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: SafetyMapSearch(onSelected: _select),
                ),
                if (!keyboard)
                  SizedBox(
                    height: 46,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final km in [1, 2, 3, 5])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('$km km'),
                              selected: _radius == km * 1000,
                              onSelected: (_) => _setRadius(km),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!keyboard)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        OutlinedButton.icon(
                          icon: Icon(
                            _mapVisible ? Icons.close : Icons.map_outlined,
                          ),
                          label: Text(
                            _mapVisible ? 'Hide map' : 'Choose on map',
                          ),
                          onPressed: () => setState(() {
                            _mapVisible = !_mapVisible;
                            if (!_mapVisible) _map = null;
                          }),
                        ),
                        TextButton.icon(
                          onPressed: _locating ? null : _locate,
                          icon: const Icon(Icons.my_location),
                          label: const Text('My location'),
                        ),
                      ],
                    ),
                  ),
                if (_mapVisible)
                  Expanded(
                    child: Stack(
                      children: [
                        GoogleMap(
                          initialCameraPosition: const CameraPosition(
                            target: _default,
                            zoom: 12.8,
                          ),
                          style: _dark ? _nightStyle : null,
                          onMapCreated: (controller) {
                            _map = controller;
                            _move();
                          },
                          onTap: (p) {
                            FocusScope.of(context).unfocus();
                            _select(p, 'Selected location');
                          },
                          circles: {
                            if (point != null)
                              Circle(
                                circleId: const CircleId('radius'),
                                center: point,
                                radius: _radius,
                                fillColor: accent.withValues(alpha: .12),
                                strokeColor: accent,
                                strokeWidth: 2,
                              ),
                          },
                          markers: {
                            if (point != null)
                              Marker(
                                markerId: const MarkerId('center'),
                                position: point,
                                icon: BitmapDescriptor.defaultMarkerWithHue(
                                  BitmapDescriptor.hueAzure,
                                ),
                                infoWindow: InfoWindow(title: _name),
                              ),
                            for (final i in _nearby)
                              Marker(
                                markerId: MarkerId('inc_${i.id}'),
                                position: LatLng(i.latitude, i.longitude),
                                icon: BitmapDescriptor.defaultMarkerWithHue(
                                  widget.samplePreview && i.isDemo
                                      ? BitmapDescriptor.hueViolet
                                      : i.resolved
                                          ? BitmapDescriptor.hueGreen
                                          : _hue(i.category),
                                ),
                                infoWindow: InfoWindow(
                                  title: widget.samplePreview && i.isDemo ? 'SAMPLE · ${i.category}' : i.category,
                                  snippet: i.resolved
                                      ? 'Cleared / ended'
                                      : i.status,
                                ),
                              ),
                          },
                          myLocationEnabled: false,
                          myLocationButtonEnabled: false,
                          mapToolbarEnabled: false,
                          zoomControlsEnabled: false,
                        ),
                      ],
                    ),
                  ),
                if (!_mapVisible)
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(12),
                      children: [
                        _summary(context),
                        const SizedBox(height: 12),
                        Text(
                          'Search an area, use your location, or choose on the map. Tap the score to see the breakdown.',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                        if (result != null)
                          TextButton(
                            onPressed: _details,
                            child: const Text('View safety breakdown'),
                          ),
                      ],
                    ),
                  )
                else if (!keyboard)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .27,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: _summary(context),
                    ),
                  ),
              ],
            ),
            ),
          ),
        );
      },
    ),
  );

  Widget _summary(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final r = _result;
    final estimate = _feed.estimated;
    final color = estimate ? colors.onSurface : r?.color ?? colors.primary;
    return Material(
      color: colors.surface.withValues(alpha: .76),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: r == null ? null : _details,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (r != null)
                    SizedBox(
                      width: 58,
                      height: 58,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: r.score / 100,
                              color: color,
                              backgroundColor: colors.surfaceContainerHighest,
                              strokeWidth: 6,
                            ),
                          ),
                          Text(
                            '${r.score}',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: colors.onSurface,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Icon(
                      Icons.shield_outlined,
                      size: 32,
                      color: colors.primary,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          r == null
                              ? (_feed.loading
                                    ? 'Loading incident reports...'
                                    : _feed.reportsMessage ??
                                          _locationMessage ??
                                          'Search an area, use GPS, or choose on the map.')
                              : '${estimate ? "Estimated score" : r.label} | ${r.incidentCount} incidents | $_radiusLabel',
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_feed.reportsReady && !_feed.loading)
                    IconButton(
                      tooltip: 'Retry reports',
                      onPressed: _feed.start,
                      icon: const Icon(Icons.refresh),
                    )
                  else if (r != null && estimate && !_feed.clearanceLoading)
                    IconButton(
                      tooltip: 'Retry clearance',
                      onPressed: _feed.retryClearance,
                      icon: const Icon(Icons.refresh),
                    )
                  else if (r != null)
                    const Icon(Icons.keyboard_arrow_up),
                ],
              ),
              if (r != null) ...[
                const SizedBox(height: 9),
                Text(
                  estimate
                      ? (_feed.clearanceLoading
                            ? 'Checking clearance. Score is provisional.'
                            : '${_feed.clearanceMessage ?? "Clearance unavailable."} Score is provisional.')
                      : 'Based on reported incidents, not a guarantee of safety.',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ],
              if (r != null && _locationMessage != null)
                Text(
                  _locationMessage!,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _details() {
    final r = _result;
    final point = _point;
    if (r == null || point == null) return;
    final estimated = _feed.estimated;
    final radius = _radius;
    final rings = [0, 0, 0];
    for (final i in _nearby) {
      final d = SafetyScoreService.distanceMeters(
        point.latitude,
        point.longitude,
        i.latitude,
        i.longitude,
      );
      rings[d <= radius / 3
          ? 0
          : d <= radius * 2 / 3
          ? 1
          : 2]++;
    }
    final entries = r.categoryCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _sheet('Area safety breakdown', [
      Text(
        '${r.score}/100 | ${estimated ? "Estimated" : r.label}',
        style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
      ),
      Text(
        '$_name | ${r.incidentCount} distinct incidents within $_radiusLabel',
      ),
      if (estimated) const Text('Clearance unavailable; score is provisional.'),
      const SizedBox(height: 16),
      const Text(
        'Report counts by distance band',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      for (var i = 0; i < 3; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(
            '${SafetyScoreService.formatRadius(radius * i / 3)} - ${SafetyScoreService.formatRadius(radius * (i + 1) / 3)}',
          ),
          trailing: Text('${rings[i]}'),
        ),
      const Divider(),
      const Text(
        'Distinct incidents by category',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      if (entries.isEmpty)
        const Text('No risk-weighted reported incidents within this radius.'),
      for (final e in entries)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(
            MyReportsScreen.categoryIcons[e.key] ?? Icons.warning_amber,
            color: MyReportsScreen.categoryColors[e.key],
          ),
          title: Text(e.key),
          trailing: Text('${e.value}'),
        ),
      const SizedBox(height: 12),
      const Text(
        'Report-based estimate; absence of reports does not prove an area is safe.',
      ),
      TextButton.icon(
        onPressed: _criteria,
        icon: const Icon(Icons.info_outline),
        label: const Text('How is the score calculated?'),
      ),
    ]);
  }

  void _criteria() => _sheet('How safety is calculated', const [
    Text(
      'Score = 100 minus weighted incident deductions. Rounded and clamped to 0-100.',
    ),
    SizedBox(height: 12),
    Text('Severity: Fire and Accident 3; Fight, Harassment and Road Damage 2.'),
    Text('Age: up to 1, 7, 30 and 90 days: 100%, 70%, 40%, 20%; older: 0%.'),
    Text('Distance: inner, middle and outer third: 100%, 60%, 30%.'),
    Text(
      'Cleared or ended incidents count 30% when clearance data is available.',
    ),
    Text(
      'Same category within 200 m and 3 hours: merged; additional reports add 25%, capped at 50%.',
    ),
    SizedBox(height: 12),
    Text('70-100 Safe | 40-69 Moderate | 0-39 Unsafe'),
    Text(
      'These are reported-risk categories, not guarantees of personal safety.',
    ),
  ]);

  void _sheet(String title, List<Widget> children) {
    final theme = _theme;
    final colors = theme.colorScheme;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: colors.surface,
      builder: (_) => Theme(
        data: theme,
        child: DefaultTextStyle(
          style: theme.textTheme.bodyMedium!.copyWith(color: colors.onSurface),
          child: DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.62,
            maxChildSize: 0.92,
            builder: (context, controller) => ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 14),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
