// SafeCity - clustered incident risk map (UC-07).
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/incident_model.dart';
import '../services/safety_evidence_feed.dart';
import '../services/safety_score_service.dart';
import '../widgets/safety_map_search.dart';
import 'map_screen.dart';
import 'my_reports_screen.dart';
import 'sos_screen.dart';
import '../services/analytics_service.dart';

class _RiskBand {
  final String label;
  final String range;
  final Color color;
  const _RiskBand(this.label, this.range, this.color);
}

const _bands = [
  _RiskBand('Low', '85-100', Color(0xff16A34A)),
  _RiskBand('Medium', '70-84', Color(0xffD4A017)),
  _RiskBand('Med-high', '40-69', Color(0xffEA580C)),
  _RiskBand('High', '0-39', Color(0xffDC2626)),
];
_RiskBand _band(int score) => score >= 85
    ? _bands[0]
    : score >= 70
    ? _bands[1]
    : score >= 40
    ? _bands[2]
    : _bands[3];

class _Zone {
  final String id;
  final String name;
  final LatLng center;
  final SafetyResult result;
  final List<IncidentModel> reports;
  const _Zone(this.id, this.name, this.center, this.result, this.reports);
  _RiskBand get band => _band(result.score);
}

class HeatmapScreen extends StatefulWidget {
  const HeatmapScreen({super.key});

  @override
  State<HeatmapScreen> createState() => _HeatmapScreenState();
}

class _HeatmapScreenState extends State<HeatmapScreen> {
  static const _default = LatLng(34.1688, 73.2215);
  static const _zoneRadius = 700.0;
  static const _clusterMeters = 500.0;
  static const _maxZones = 15;
  final _feed = SafetyEvidenceFeed();
  final _pages = PageController(viewportFraction: .94);
  GoogleMapController? _map;
  String? _nightStyle;
  bool _dark = false;
  bool _locating = false;
  bool _majorOnly = false;
  bool _initialFit = false;
  String _category = 'All';
  int _days = 90;
  double? _radius;
  LatLng? _anchor;
  String _anchorName = 'All reported areas';
  String? _gpsMessage;
  int _locationRun = 0;
  List<_Zone> _zones = const [];
  int _zoneCount = 0;
  int _filteredCount = 0;
  String? _selectedId;
  Set<Circle> _circles = const {};

  @override
  void initState() {
    super.initState();
    AnalyticsService.log(AnalyticsEvent.heatmapViewed);
    _feed.addListener(_rebuild);
    _feed.start(monitorHeatmap: true);
    _loadStyle();
  }

  Future<void> _loadStyle() async {
    try {
      final s = await rootBundle.loadString(
        'assets/map_styles/night_style.json',
      );
      if (mounted) setState(() => _nightStyle = s);
    } catch (_) {
      // Keep the default map style if the optional asset is unavailable.
    }
  }

  @override
  void dispose() {
    _locationRun++;
    _feed.removeListener(_rebuild);
    _feed.dispose();
    _pages.dispose();
    super.dispose();
  }

  ThemeData get _theme => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff2563EB),
      brightness: _dark ? Brightness.dark : Brightness.light,
    ),
  );

  double _distance(LatLng a, LatLng b) => SafetyScoreService.distanceMeters(
    a.latitude,
    a.longitude,
    b.latitude,
    b.longitude,
  );
  LatLng _point(IncidentModel i) => LatLng(i.latitude, i.longitude);
  double _risk(IncidentModel i) => SafetyScoreService.incidentRisk(
    i.category,
    i.createdAt,
    i.resolved
        ? SafetyScoreService.clearedWeight
        : SafetyScoreService.trustFor(i.status),
    _feed.now,
  );

  void _rebuild() {
    if (!mounted) return;
    final anchor = _anchor;
    final radius = _radius;
    final cutoff = _feed.now.subtract(Duration(days: _days));
    final reports = _feed.incidents
        .where(
          (i) =>
              (_category == 'All' || i.category == _category) &&
              (i.createdAt == null || !i.createdAt!.isBefore(cutoff)) &&
              (anchor == null ||
                  radius == null ||
                  _distance(anchor, _point(i)) <= radius),
        )
        .toList();
    // Compute severity once per report, then cluster deterministically.
    final risks = {for (final i in reports) i.id: _risk(i)};
    reports.sort((a, b) {
      final byRisk = risks[b.id]!.compareTo(risks[a.id]!);
      return byRisk != 0 ? byRisk : a.id.compareTo(b.id);
    });
    final assigned = <String>{};
    final zones = <_Zone>[];
    for (final seed in reports) {
      if (assigned.contains(seed.id)) continue;
      final center = _point(seed);
      final members = <IncidentModel>[];
      for (final i in reports) {
        if (assigned.contains(i.id) ||
            _distance(center, _point(i)) > _clusterMeters) {
          continue;
        }
        assigned.add(i.id);
        members.add(i);
      }
      // Filters select displayed zones; the overall score uses ALL available
      // incident categories and the same 700 m radius at this exact centre.
      final result = SafetyScoreService.scoreAt(
        lat: center.latitude,
        lng: center.longitude,
        incidents: _feed.incidents,
        radiusMeters: _zoneRadius,
        now: _feed.now,
      );
      if (_majorOnly && result.score >= 85) continue;
      final name = seed.address.trim().isEmpty
          ? 'Area ${center.latitude.toStringAsFixed(3)}, ${center.longitude.toStringAsFixed(3)}'
          : seed.address;
      zones.add(
        _Zone(seed.id, name, center, result, List.unmodifiable(members)),
      );
    }
    zones.sort((a, b) {
      final byScore = a.result.score.compareTo(b.result.score);
      return byScore != 0 ? byScore : a.id.compareTo(b.id);
    });
    final visible = zones.take(_maxZones).toList();
    _Zone? selected = visible.isEmpty ? null : visible.first;
    for (final z in visible) {
      if (z.id == _selectedId) {
        selected = z;
        break;
      }
    }
    final selection = selected;
    setState(() {
      _filteredCount = reports.length;
      _zoneCount = zones.length;
      _zones = visible;
      _selectedId = selection?.id;
      _circles = _buildCircles(visible);
    });
    if (selection != null) {
      final index = visible.indexOf(selection);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_pages.hasClients ||
            index >= _zones.length ||
            _zones[index].id != _selectedId) {
          return;
        }
        if ((_pages.page ?? 0).round() != index) _pages.jumpToPage(index);
      });
    }
    if (!_initialFit && _map != null && visible.isNotEmpty && _anchor == null) {
      _initialFit = true;
      _fit();
    }
  }

  Set<Circle> _buildCircles(List<_Zone> zones) => {
    for (final z in zones) ...[
      Circle(
        circleId: CircleId('outer_${z.id}'),
        center: z.center,
        radius: _zoneRadius,
        fillColor: z.band.color.withValues(alpha: .13),
        strokeColor: z.band.color.withValues(alpha: .55),
        strokeWidth: 1,
      ),
      Circle(
        circleId: CircleId('inner_${z.id}'),
        center: z.center,
        radius: 350,
        fillColor: z.band.color.withValues(alpha: .37),
        strokeColor: z.id == _selectedId
            ? const Color(0xff2563EB)
            : z.band.color,
        strokeWidth: z.id == _selectedId ? 3 : 1,
        zIndex: 2,
        consumeTapEvents: true,
        onTap: () {
          _selectZone(z);
          _details(z);
        },
      ),
    ],
  };

  Future<void> _move(CameraUpdate update) async {
    final map = _map;
    if (map == null) return;
    try {
      await map.animateCamera(update);
    } catch (_) {
      // Map may not yet be laid out, or may have been detached.
    }
  }

  void _fit() {
    if (_zones.isEmpty) {
      if (_anchor != null) _move(CameraUpdate.newLatLngZoom(_anchor!, 13));
      return;
    }
    if (_zones.length == 1) {
      _move(CameraUpdate.newLatLngZoom(_zones.first.center, 14));
      return;
    }
    var minLat = 90.0, maxLat = -90.0, minLng = 180.0, maxLng = -180.0;
    for (final z in _zones) {
      minLat = math.min(minLat, z.center.latitude);
      maxLat = math.max(maxLat, z.center.latitude);
      minLng = math.min(minLng, z.center.longitude);
      maxLng = math.max(maxLng, z.center.longitude);
    }
    if (maxLng - minLng > 180) {
      _move(CameraUpdate.newLatLngZoom(_zones.first.center, 5));
      return;
    }
    _move(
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
    );
  }

  void _selectZone(_Zone z, {bool fromPage = false}) {
    if (!_zones.any((x) => x.id == z.id)) return;
    setState(() {
      _selectedId = z.id;
      _circles = _buildCircles(_zones);
    });
    _move(CameraUpdate.newLatLngZoom(z.center, 14.5));
    if (!fromPage && _pages.hasClients) {
      final index = _zones.indexWhere((x) => x.id == z.id);
      if (index >= 0) {
        _pages.animateToPage(
          index,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    }
  }

  void _selectArea(LatLng p, String name) {
    _locationRun++;
    setState(() {
      _anchor = p;
      _anchorName = name;
      _radius ??= 3000;
      _locating = false;
      _gpsMessage = null;
      _selectedId = null;
    });
    _rebuild();
    _move(CameraUpdate.newLatLngZoom(p, 13));
  }

  Future<void> _locate() async {
    final run = ++_locationRun;
    setState(() {
      _locating = true;
      _gpsMessage = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Location disabled');
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.denied ||
          p == LocationPermission.deniedForever) {
        throw StateError('Permission denied');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted || run != _locationRun) return;
      _selectArea(
        LatLng(position.latitude, position.longitude),
        'Your current area',
      );
    } catch (_) {
      if (!mounted || run != _locationRun) return;
      setState(() {
        _locating = false;
        _gpsMessage = 'GPS unavailable. Retry or search an area.';
      });
    }
  }

  void _filter(VoidCallback change) {
    setState(() {
      change();
      _selectedId = null;
    });
    _rebuild();
    if (_pages.hasClients && _zones.isNotEmpty) _pages.jumpToPage(0);
    _fit();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: _theme,
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
        return Scaffold(
          backgroundColor: _dark
              ? const Color(0xff0B1425)
              : const Color(0xffF3F6FB),
          appBar: AppBar(
            backgroundColor: colors.surface,
            foregroundColor: colors.onSurface,
            elevation: 0,
            systemOverlayStyle: _dark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            title: const Text(
              'Incident Heatmap',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            actions: [
              IconButton(
                tooltip: 'Risk legend',
                onPressed: _legend,
                icon: const Icon(Icons.layers_outlined),
              ),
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
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: SafetyMapSearch(onSelected: _selectArea),
                ),
                if (!keyboard) ...[
                  SizedBox(
                    height: 43,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: FilterChip(
                            label: const Text('Major only'),
                            selected: _majorOnly,
                            onSelected: (v) => _filter(() => _majorOnly = v),
                          ),
                        ),
                        for (final category in [
                          'All',
                          ...SafetyScoreService.categories,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category),
                              selected: category == _category,
                              onSelected: (_) =>
                                  _filter(() => _category = category),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _anchorName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        PopupMenuButton<int>(
                          tooltip: 'Time filter',
                          initialValue: _days,
                          onSelected: (v) => _filter(() => _days = v),
                          itemBuilder: (_) => [
                            for (final d in [1, 7, 30, 90])
                              PopupMenuItem(
                                value: d,
                                child: Text('Last $d day${d == 1 ? "" : "s"}'),
                              ),
                          ],
                          child: _filterLabel(
                            context,
                            '${_days}d',
                            Icons.schedule,
                          ),
                        ),
                        const SizedBox(width: 6),
                        PopupMenuButton<double>(
                          tooltip: 'Area radius',
                          initialValue: _radius ?? 0.0,
                          onSelected: (v) {
                            if (v > 0 && _anchor == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Search an area or use My location first.',
                                  ),
                                ),
                              );
                              return;
                            }
                            _filter(() {
                              _radius = v == 0 ? null : v;
                              if (v == 0) _anchorName = 'All reported areas';
                            });
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 0.0,
                              child: Text('All areas'),
                            ),
                            for (final km in [1, 3, 5, 10])
                              PopupMenuItem(
                                value: km * 1000.0,
                                child: Text('$km km from selected area'),
                              ),
                          ],
                          child: _filterLabel(
                            context,
                            _radius == null
                                ? 'All areas'
                                : SafetyScoreService.formatRadius(_radius!),
                            Icons.radar,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 5),
                ],
                Expanded(
                  child: Stack(
                    children: [
                      GoogleMap(
                        initialCameraPosition: const CameraPosition(
                          target: _default,
                          zoom: 12,
                        ),
                        style: _dark ? _nightStyle : null,
                        circles: _circles,
                        markers: {
                          if (_anchor != null && _radius != null)
                            Marker(
                              markerId: const MarkerId('area'),
                              position: _anchor!,
                              icon: BitmapDescriptor.defaultMarkerWithHue(
                                BitmapDescriptor.hueAzure,
                              ),
                              infoWindow: InfoWindow(title: _anchorName),
                            ),
                        },
                        onMapCreated: (controller) {
                          _map = controller;
                          if (_zones.isNotEmpty) {
                            _initialFit = true;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _fit();
                            });
                          }
                        },
                        myLocationEnabled: false,
                        myLocationButtonEnabled: false,
                        zoomControlsEnabled: false,
                        mapToolbarEnabled: false,
                      ),
                      Positioned(
                        right: 12,
                        bottom: 18,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FloatingActionButton.small(
                              heroTag: 'hm_sos',
                              tooltip: 'Emergency SOS',
                              backgroundColor: const Color(0xffDC2626),
                              foregroundColor: Colors.white,
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const SosScreen(),
                                ),
                              ),
                              child: const Icon(Icons.sos),
                            ),
                            const SizedBox(height: 8),
                            FloatingActionButton.small(
                              heroTag: 'hm_fit',
                              tooltip: 'Fit displayed zones',
                              onPressed: _fit,
                              child: const Icon(Icons.zoom_out_map),
                            ),
                            const SizedBox(height: 8),
                            FloatingActionButton.small(
                              heroTag: 'hm_location',
                              tooltip: 'My location',
                              onPressed: _locating ? null : _locate,
                              child: _locating
                                  ? const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Icons.my_location),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (!keyboard) ...[
                  _dataBar(context),
                  if (_zones.isNotEmpty)
                    SizedBox(
                      height: 122,
                      child: PageView.builder(
                        controller: _pages,
                        itemCount: _zones.length,
                        onPageChanged: (i) {
                          if (i < _zones.length) {
                            _selectZone(_zones[i], fromPage: true);
                          }
                        },
                        itemBuilder: (_, i) => _zoneCard(context, _zones[i], i),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );

  Widget _filterLabel(BuildContext context, String text, IconData icon) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14),
            const SizedBox(width: 4),
            Text(
              text,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const Icon(Icons.expand_more, size: 15),
          ],
        ),
      );

  Widget _dataBar(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    final text = _feed.loading
        ? 'Loading incident reports...'
        : !_feed.reportsReady
        ? _feed.reportsMessage ?? 'Incident data unavailable.'
        : _zones.isEmpty
        ? (_filteredCount == 0
              ? 'No matching reported incidents.'
              : 'No major zones in this selection.')
        : '${_zones.length} of $_zoneCount zones | $_filteredCount matching reports';
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
              if (!_feed.reportsReady && !_feed.loading)
                IconButton(
                  tooltip: 'Retry reports',
                  visualDensity: VisualDensity.compact,
                  onPressed: _feed.start,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
            ],
          ),
          if (_feed.reportsReady)
            Text(
              _feed.estimated
                  ? 'Estimated zones - clearance data unavailable.'
                  : 'Reported risk only | 700 m overall zone scores',
              style: TextStyle(fontSize: 11, color: color.onSurfaceVariant),
            ),
          if (_gpsMessage != null)
            Text(
              _gpsMessage!,
              style: TextStyle(fontSize: 11, color: color.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _zoneCard(BuildContext context, _Zone zone, int index) {
    final colors = Theme.of(context).colorScheme;
    final selected = zone.id == _selectedId;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: selected ? colors.primary : colors.outlineVariant,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () {
            _selectZone(zone);
            _details(zone);
          },
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: zone.band.color.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    '${zone.result.score}',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Zone ${index + 1}/${_zones.length} | ${_feed.estimated ? "Estimated" : zone.band.label}',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        zone.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${zone.reports.length} matching reports | 700 m score',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _legend() => _sheet('Reported risk levels', [
    for (final band in _bands)
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(radius: 10, backgroundColor: band.color),
        title: Text(band.label),
        trailing: Text(band.range),
      ),
    const Text(
      'Every zone uses the shared score at its centre within 700 m. Filters change which zones appear, not their overall risk calculation.',
    ),
    const SizedBox(height: 12),
    const Text(
      'Zones show reported incidents, not a prediction or a guarantee of safety. Up to 15 highest-risk matching zones are displayed.',
    ),
  ]);

  void _details(_Zone zone) {
    final entries = zone.result.categoryCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final recent = [...zone.reports]
      ..sort(
        (a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
    _sheet(zone.name, [
      Text(
        '${zone.result.score}/100 | ${_feed.estimated ? "Estimated" : zone.band.label}',
        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
      ),
      Text(
        '${zone.result.incidentCount} distinct incidents in overall 700 m score',
      ),
      if (_feed.estimated)
        const Text(
          'Clearance unavailable. This is a provisional report-based estimate.',
        ),
      const SizedBox(height: 12),
      const Text(
        'Overall category breakdown',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      for (final e in entries)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(
            MyReportsScreen.categoryIcons[e.key] ?? Icons.warning,
            color: MyReportsScreen.categoryColors[e.key],
          ),
          title: Text(e.key),
          trailing: Text('${e.value}'),
        ),
      const Divider(),
      Text(
        'Latest matching reports (${zone.reports.length})',
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      for (final i in recent.take(5))
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(i.category),
          subtitle: Text(
            '${i.resolved ? "Cleared / ended" : i.status} | ${i.description}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      const SizedBox(height: 12),
      const Text(
        'Risk based on available reports, not proof of personal safety.',
      ),
      FilledButton.icon(
        onPressed: () {
          Navigator.of(context).pop();
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => MapScreen(
                focusLat: zone.center.latitude,
                focusLng: zone.center.longitude,
                focusTitle: zone.name,
                focusSnippet:
                    'Reported risk zone | ${zone.reports.length} matching reports',
              ),
            ),
          );
        },
        icon: const Icon(Icons.map_outlined),
        label: const Text('Open on Live Map'),
      ),
    ]);
  }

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
