import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'geoapify_routing.dart';
import 'route_guard.dart';

/// Driving directions.
///
/// With GEOAPIFY_API_KEY: Geoapify first, optional OSRM backup.
/// Without it, legacy provider order:
///   1. Google Directions API (classic)
///   2. Google Routes API
///   3. OSRM (OpenStreetMap routing) — FREE, no API key, no credit card
/// The answer is always converted to the classic Google shape
/// (routes -> legs[0].distance/duration.text + overview_polyline.points),
/// so MapScreen and the Safe Route scoring don't change.
///
/// ALTERNATIVE ROUTES (Safe Route Suggestion, M5)
/// The free OSRM server returns only ONE route in Abbottabad, so SafeCity
/// builds the alternatives itself (tested on real Abbottabad trips: 3-5
/// different, drivable routes per trip):
///   1. Hotspot avoidance: for every serious incident close to the fastest
///      route ([avoid] points from MapScreen), a waypoint 500 m to its left
///      and right forces a route around it.
///   2. Side routes: waypoints left / right of the fastest route at 1/3,
///      1/2 and 2/3 of the way.
///   3. Clean-up: a waypoint on a side street makes OSRM drive in and come
///      back ("out-and-back"); such routes are re-routed through the point
///      where the detour starts, or dropped. Routes much longer than the
///      fastest (> 60 % or > 10 min) and near-duplicates (> 80 % shared
///      road) are removed. At most [maxRoutes] routes are returned.
/// MapScreen then scores every route with SafetyScoreService and picks the
/// safest one with a reasonable detour.
class DirectionsService {
  DirectionsService({String? geoapifyApiKey, http.Client? geoapifyClient})
    : _geo = GeoapifyRouting(apiKey: geoapifyApiKey, client: geoapifyClient);
  final GeoapifyRouting _geo;
  static const String apiKey = "AIzaSyAU3UxNT9xlSea9G3iDbIYBDJDqGojSU5s";
  static DateTime? _legacyRetryAfter;
  static DateTime? _routesRetryAfter;
  static bool get _legacyBlocked =>
      _legacyRetryAfter?.isAfter(DateTime.now()) ?? false;
  static bool get _routesBlocked =>
      _routesRetryAfter?.isAfter(DateTime.now()) ?? false;
  static const _httpTimeout = Duration(seconds: 5);
  static const _alternativeBudget = Duration(seconds: 5);

  static bool _usableRoute(dynamic route) {
    try {
      final points = route['overview_polyline']['points'];
      final leg = route['legs'][0];
      final seconds = leg['duration']['value'];
      final meters = leg['distance']['value'];
      if (points is! String ||
          seconds is! num ||
          !seconds.isFinite ||
          seconds <= 0 ||
          meters is! num ||
          !meters.isFinite ||
          meters < 0) {
        return false;
      }
      final decoded = _decode(points);
      return decoded.length >= 2 &&
          decoded.every(
            (p) =>
                p[0].isFinite &&
                p[1].isFinite &&
                p[0].abs() <= 90 &&
                p[1].abs() <= 180,
          );
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> getDirections({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
    bool alternatives = false, // M5: ask for multiple routes
    List<List<double>> avoid = const [], // [lat, lng] incident hotspots
    bool hazardPreview = false,
  }) async {
    if (_geo.configured) {
      return _geoDirections(
        originLat,
        originLng,
        destLat,
        destLng,
        alternatives,
        avoid,
      );
    }
    if (!_legacyBlocked) {
      try {
        final url =
            "https://maps.googleapis.com/maps/api/directions/json"
            "?origin=$originLat,$originLng"
            "&destination=$destLat,$destLng"
            "&mode=driving"
            "${alternatives ? "&alternatives=true" : ""}"
            "&key=$apiKey";
        final r = await http.get(Uri.parse(url)).timeout(_httpTimeout);
        if (r.statusCode == 200) {
          final json = jsonDecode(r.body);
          final raw = json["routes"];
          final valid = raw is List ? raw.where(_usableRoute).toList() : [];
          if (json["status"] == "OK" && valid.isNotEmpty) {
            final routes = valid
                .map(
                  (r) => <String, dynamic>{
                    ...Map<String, dynamic>.from(r),
                    'provider': 'google_directions',
                  },
                )
                .toList();
            if (hazardPreview) {
              if (kDebugMode) {
                debugPrint('HAZARD_QA rawGoogle=${routes.length}');
              }
              return {'status': 'OK', 'routes': routes};
            }
            return _completeGoogleRoutes(
              routes,
              originLat,
              originLng,
              destLat,
              destLng,
              alternatives,
              avoid,
            );
          }
          debugPrint(
            "getDirections Google status: ${json["status"]} "
            "${json["error_message"] ?? ""}",
          );
          if (json["status"] == "REQUEST_DENIED" ||
              json["status"] == "OVER_QUERY_LIMIT") {
            _legacyRetryAfter = DateTime.now().add(const Duration(minutes: 2));
          }
        } else {
          debugPrint("Directions API HTTP ${r.statusCode}");
          if (r.statusCode == 403 || r.statusCode == 429) {
            _legacyRetryAfter = DateTime.now().add(const Duration(minutes: 2));
          }
        }
      } catch (e) {
        debugPrint("getDirections error: ${e.runtimeType}");
      }
    }

    if (!_routesBlocked) {
      final r = await _routesApi(
        originLat,
        originLng,
        destLat,
        destLng,
        alternatives,
      );
      if (r != null) {
        if (hazardPreview) {
          if (kDebugMode) {
            debugPrint(
              'HAZARD_QA rawGoogleRoutes=${(r['routes'] as List).length}',
            );
          }
          return r;
        }
        return _completeGoogleRoutes(
          (r['routes'] as List).whereType<Map<String, dynamic>>().toList(),
          originLat,
          originLng,
          destLat,
          destLng,
          alternatives,
          avoid,
        );
      }
    }

    return _osrm(
      originLat,
      originLng,
      destLat,
      destLng,
      alternatives,
      avoid,
      false,
      hazardPreview,
    );
  }

  /// Keep successful Google routes. Search the existing fallback only when
  /// alternatives are insufficient or none clears the supplied hotspots.
  Future<Map<String, dynamic>> _completeGoogleRoutes(
    List<Map<String, dynamic>> routes,
    double oLat,
    double oLng,
    double dLat,
    double dLng,
    bool alternatives,
    List<List<double>> avoid,
  ) async {
    final hazards = avoid.where(GeoapifyRouting.validPoint).toList();
    final needsBackup =
        alternatives &&
        (routes.length < 2 ||
            (hazards.isNotEmpty &&
                !routes.any((r) => _avoidsGeoHazards(r, hazards))));
    var kept = routes;
    if (needsBackup) {
      final backup = await _optionalOsrm(oLat, oLng, dLat, dLng, true, hazards);
      final raw = backup?['routes'];
      if (raw is List) {
        kept = _mergeGeoCandidates([
          ...routes,
          ...raw.whereType<Map<String, dynamic>>().where(_usableRoute),
        ], hazards);
        // Preserve a Google option even when the fallback is faster.
        if (!kept.any((r) => routes.contains(r))) {
          if (kept.length >= maxRoutes) {
            final blocked = kept.lastIndexWhere(
              (r) => hazards.isEmpty || !_avoidsGeoHazards(r, hazards),
            );
            kept.removeAt(blocked < 0 ? kept.length - 1 : blocked);
          }
          kept.add(routes.first);
          kept.sort((a, b) => _secs(a).compareTo(_secs(b)));
        }
      }
    }
    if (kDebugMode) {
      debugPrint(
        'ROUTE_QA google=${routes.length} returned=${kept.length} '
        'providers=${kept.map((r) => r["provider"]).toSet().join(",")} '
        'hazards=${hazards.length} '
        'clear=${hazards.isEmpty ? "-" : kept.where((r) => _avoidsGeoHazards(r, hazards)).length}',
      );
    }
    return {'status': 'OK', 'routes': kept};
  }

  /// Geoapify is primary in configured mode; no Google REST calls in this mode.
  Future<Map<String, dynamic>?> _geoDirections(
    double oLat,
    double oLng,
    double dLat,
    double dLng,
    bool alternatives,
    List<List<double>> avoid, {
    bool forceDetour = false,
  }) async {
    final origin = [oLat, oLng], destination = [dLat, dLng];
    if (!GeoapifyRouting.validPoint(origin) ||
        !GeoapifyRouting.validPoint(destination)) {
      return null;
    }
    final hazards = avoid.where(GeoapifyRouting.validPoint).take(3).toList();
    final responses = await Future.wait([
      _geo.request(origin, destination),
      if (alternatives) _geo.request(origin, destination, type: 'short'),
      if (alternatives && hazards.isEmpty)
        _geo.request(origin, destination, type: 'less_maneuvers'),
      if (alternatives && hazards.isNotEmpty)
        _geo.request(origin, destination, avoid: hazards),
      if (forceDetour && hazards.isNotEmpty)
        _geo.request(origin, destination, type: 'short', avoid: hazards),
    ]);
    final candidates = responses.expand((r) => r).where(_usableRoute).toList();
    var kept = _mergeGeoCandidates(candidates, hazards);
    if (kDebugMode && hazards.isNotEmpty) {
      debugPrint(
        'HAZARD_QA provider raw=${candidates.length} '
        'rawClear=${candidates.where((r) => _avoidsGeoHazards(r, hazards)).length} '
        'kept=${kept.length} '
        'keptClear=${kept.where((r) => _avoidsGeoHazards(r, hazards)).length}',
      );
    }
    // Keep a usable Geoapify route even if the optional OSRM request fails.
    // The existing OSRM waypoint generator also handles hazard detours.
    final needsBackup =
        kept.isEmpty ||
        (alternatives &&
            (kept.length < 2 ||
                (hazards.isNotEmpty &&
                    !kept.any((r) => _avoidsGeoHazards(r, hazards)))));
    if (needsBackup) {
      try {
        final backup = await _osrm(
          oLat,
          oLng,
          dLat,
          dLng,
          alternatives,
          hazards,
          forceDetour,
        );
        final raw = backup?['routes'];
        if (kDebugMode && hazards.isNotEmpty) {
          final routes = raw is List
              ? raw
                    .whereType<Map<String, dynamic>>()
                    .where(_usableRoute)
                    .toList()
              : <Map<String, dynamic>>[];
          debugPrint(
            'HAZARD_QA osrm raw=${routes.length} '
            'clear=${routes.where((r) => _avoidsGeoHazards(r, hazards)).length}',
          );
        }
        if (raw is List) {
          kept = _mergeGeoCandidates([
            ...candidates,
            ...raw.whereType<Map<String, dynamic>>().where(_usableRoute),
          ], hazards);
        }
      } catch (e) {
        debugPrint('Optional OSRM backup: ${e.runtimeType}');
      }
    }
    if (kept.isEmpty) return null;
    debugPrint('Geoapify-first routing returned ${kept.length} route(s)');
    return {'status': 'OK', 'routes': kept};
  }

  static bool _avoidsGeoHazards(
    Map<String, dynamic> r,
    List<List<double>> hazards,
  ) {
    final points = _decode(_poly(r));
    return hazards.every(
      (h) => RouteGuard.distanceToRoute(points, h) > RouteGuard.corridorMeters,
    );
  }

  static List<Map<String, dynamic>> _mergeGeoCandidates(
    List<Map<String, dynamic>> candidates,
    List<List<double>> hazards,
  ) {
    if (candidates.isEmpty) return [];
    candidates.sort((a, b) => _secs(a).compareTo(_secs(b)));
    final base = candidates.first;
    final limit = math.max(_secs(base) * 1.6, _secs(base) + 600.0);
    final kept = <Map<String, dynamic>>[base];
    // Keep hazard-avoiding candidates ahead of other optional alternatives.
    final others = candidates.skip(1).toList();
    if (hazards.isNotEmpty) {
      others.sort((a, b) {
        final aSafe = _avoidsGeoHazards(a, hazards),
            bSafe = _avoidsGeoHazards(b, hazards);
        return aSafe == bSafe ? _secs(a).compareTo(_secs(b)) : (aSafe ? -1 : 1);
      });
    }
    for (final route in others) {
      if (kept.length >= maxRoutes) break;
      final avoids = hazards.isNotEmpty && _avoidsGeoHazards(route, hazards);
      // A hazard-clear route may exceed the ordinary detour budget. Preserve it
      // as an option; MapScreen still enforces its automatic-selection limit,
      // checks all active incidents and requires consent for a hazard switch.
      if (_secs(route) > limit && !avoids) continue;
      if (kDebugMode && avoids && _secs(route) > limit) {
        debugPrint(
          'HAZARD_QA preserving longer clear candidate: '
          '${_secs(route)}s (ordinary limit ${limit.round()}s)',
        );
      }
      final path = _decode(_poly(route));
      if (kept.any(
        (r) =>
            _poly(r) == _poly(route) ||
            (_overlap(path, _decode(_poly(r))) > 0.8 &&
                !(avoids && !_avoidsGeoHazards(r, hazards))),
      )) {
        continue;
      }
      kept.add(route);
    }
    kept.sort((a, b) => _secs(a).compareTo(_secs(b)));
    return kept;
  }

  // A failed optional provider must not discard an already usable route.
  Future<Map<String, dynamic>?> _optionalOsrm(
    double oLat,
    double oLng,
    double dLat,
    double dLng,
    bool alternatives,
    List<List<double>> avoid,
  ) async {
    try {
      return await _osrm(oLat, oLng, dLat, dLng, alternatives, avoid);
    } catch (e) {
      debugPrint("Optional OSRM alternatives: ${e.runtimeType}");
      return null;
    }
  }

  /// Explicit second search if the normal providers' routes still cross a hazard.
  Future<Map<String, dynamic>?> getHazardDetours({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
    required List<List<double>> avoid,
    bool hazardPreview = false,
  }) => _geo.configured
      ? _geoDirections(
          originLat,
          originLng,
          destLat,
          destLng,
          true,
          avoid,
          forceDetour: true,
        )
      : _osrm(
          originLat,
          originLng,
          destLat,
          destLng,
          true,
          avoid,
          true,
          hazardPreview,
        );

  static String _km(int m) =>
      m < 1000 ? "$m m" : "${(m / 1000).toStringAsFixed(1)} km";

  static String _mins(int s) {
    final m = (s / 60).round();
    if (m < 60) return "$m min";
    return "${m ~/ 60} hr ${m % 60} min";
  }

  static Map<String, dynamic> _route(String polyline, int meters, int secs) => {
    "overview_polyline": {"points": polyline},
    "legs": [
      {
        "distance": {"text": _km(meters), "value": meters},
        "duration": {"text": _mins(secs), "value": secs},
      },
    ],
  };

  Future<Map<String, dynamic>?> _routesApi(
    double oLat,
    double oLng,
    double dLat,
    double dLng,
    bool alternatives,
  ) async {
    try {
      final r = await http
          .post(
            Uri.parse(
              "https://routes.googleapis.com/directions/v2:computeRoutes",
            ),
            headers: {
              "Content-Type": "application/json",
              "X-Goog-Api-Key": apiKey,
              "X-Goog-FieldMask":
                  "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline",
            },
            body: jsonEncode({
              "origin": {
                "location": {
                  "latLng": {"latitude": oLat, "longitude": oLng},
                },
              },
              "destination": {
                "location": {
                  "latLng": {"latitude": dLat, "longitude": dLng},
                },
              },
              "travelMode": "DRIVE",
              "computeAlternativeRoutes": alternatives,
            }),
          )
          .timeout(_httpTimeout);
      if (r.statusCode != 200) {
        debugPrint("Routes API HTTP ${r.statusCode}");
        if (r.statusCode == 403 || r.statusCode == 429) {
          _routesRetryAfter = DateTime.now().add(const Duration(minutes: 2));
        }
        return null;
      }
      final routes = <Map<String, dynamic>>[];
      for (final x in (jsonDecode(r.body)["routes"] as List?) ?? []) {
        final meters = (x["distanceMeters"] as num?)?.toInt() ?? 0;
        final duration = double.tryParse(
          (x["duration"] ?? "0s").toString().replaceAll("s", ""),
        );
        if (duration == null || !duration.isFinite || duration <= 0) continue;
        final route = _route(
          x["polyline"]?["encodedPolyline"] ?? "",
          meters,
          duration.ceil(),
        );
        if (_usableRoute(route)) {
          route['provider'] = 'google_routes';
          routes.add(route);
        }
      }
      return routes.isEmpty ? null : {"status": "OK", "routes": routes};
    } catch (e) {
      debugPrint("Routes API error: ${e.runtimeType}");
      return null;
    }
  }

  static const int maxRoutes = 4;

  /// FREE: public OSRM server (OpenStreetMap roads). Its "polyline" geometry
  /// uses the same encoding as Google, so decodePolyline works unchanged.
  /// Alternatives are generated as described in the class comment.
  Future<Map<String, dynamic>?> _osrm(
    double oLat,
    double oLng,
    double dLat,
    double dLng,
    bool alternatives, [
    List<List<double>> avoid = const [],
    bool forceWaypointSearch = false,
    bool hazardPreview = false,
  ]) async {
    final first = await _osrmCall([
      [oLat, oLng],
      [dLat, dLng],
    ], alternatives && !forceWaypointSearch);
    if (first.isEmpty) return null;
    if (!alternatives) return {"status": "OK", "routes": first};

    final alternativeClock = Stopwatch()..start();

    // Fastest route = reference for detour limits and waypoints.
    first.sort((a, b) => _secs(a).compareTo(_secs(b)));
    final base = first.first;
    final basePts = _decode(_poly(base));
    final samples = _sample(basePts, 100);
    final hazards = avoid.where(GeoapifyRouting.validPoint).toList();
    final rawPreview = <Map<String, dynamic>>[...first];
    var kept = _mergeGeoCandidates([...first], hazards);
    bool hasClear() =>
        hazards.isNotEmpty && kept.any((r) => _avoidsGeoHazards(r, hazards));

    // ---- candidate waypoints ----
    final waypoints = <List<double>>[];
    // 1. around incident hotspots that lie on the fastest route
    for (final h in hazards.take(3)) {
      int bi = -1;
      double bd = double.infinity;
      for (int i = 0; i < samples.length; i++) {
        final d = _dist(samples[i], h);
        if (d < bd) {
          bd = d;
          bi = i;
        }
      }
      if (bi < 0 || bd > 300) continue; // not on this route
      final dir = _direction(samples, bi);
      // The explicit second search should not simply repeat the first pass.
      // Bounded waypoint requests; the actual returned road geometry is
      // always checked by the caller against active incident corridors.
      final offsets = forceWaypointSearch ? [300.0, 900.0] : [500.0];
      for (final offset in offsets) {
        waypoints.add(_offset(h, dir, offset));
        waypoints.add(_offset(h, dir, -offset));
      }
    }
    // 2. side routes at 1/3, 1/2, 2/3 of the way
    final baseMeters = _meters(base).toDouble();
    final off = (baseMeters * 0.18).clamp(350.0, 1500.0);
    if (baseMeters > 400 && samples.length > 4) {
      for (final f in [0.33, 0.5, 0.66]) {
        final i = (samples.length * f)
            .floor()
            .clamp(0, samples.length - 1)
            .toInt();
        final dir = _direction(samples, i);
        waypoints.add(_offset(samples[i], dir, off));
        waypoints.add(_offset(samples[i], dir, -off));
      }
    }

    // ---- route through each waypoint (4 at a time) ----
    // Preserve a bounded request count even during an explicit detour search.
    if (waypoints.length > 12) waypoints.removeRange(12, waypoints.length);
    for (int start = 0; start < waypoints.length; start += 4) {
      if ((kept.length >= maxRoutes && (hazards.isEmpty || hasClear())) ||
          alternativeClock.elapsed >= _alternativeBudget) {
        break;
      }
      final batch = waypoints.skip(start).take(4).toList();
      List<Map<String, dynamic>?> results;
      try {
        results = await Future.wait(
          batch.map(
            (w) => _viaClean(oLat, oLng, w, dLat, dLng, alternativeClock),
          ),
        );
      } catch (e) {
        debugPrint("OSRM alternative batch: ${e.runtimeType}");
        break;
      }
      if (hazardPreview) {
        rawPreview.addAll(results.whereType<Map<String, dynamic>>());
      }
      kept = _mergeGeoCandidates([
        ...kept,
        ...results.whereType<Map<String, dynamic>>(),
      ], hazards);
    }

    // Fastest first; clear candidates survive the normal duration/overlap cap.
    kept.sort((a, b) => _secs(a).compareTo(_secs(b)));
    if (kDebugMode) {
      debugPrint(
        'ROUTE_QA osrm returned=${kept.length} '
        'hazards=${hazards.length} '
        'clear=${hazards.isEmpty ? "-" : kept.where((r) => _avoidsGeoHazards(r, hazards)).length}',
      );
    }
    if (hazardPreview) {
      if (kDebugMode) {
        debugPrint('HAZARD_QA rawOsrm=${rawPreview.length}');
      }
      return {'status': 'OK', 'routes': rawPreview};
    }
    return {"status": "OK", "routes": kept};
  }

  /// Route origin -> waypoint -> destination without an "out-and-back"
  /// detour near the waypoint (re-routes through the detour start, max 2x).
  Future<Map<String, dynamic>?> _viaClean(
    double oLat,
    double oLng,
    List<double> w,
    double dLat,
    double dLng,
    Stopwatch clock,
  ) async {
    var wp = w;
    for (int k = 0; k < 3; k++) {
      final remaining = _alternativeBudget - clock.elapsed;
      if (remaining <= Duration.zero) return null;
      final r = await _osrmCall(
        [
          [oLat, oLng],
          wp,
          [dLat, dLng],
        ],
        false,
        remaining,
      );
      if (r.isEmpty) return null;
      final spur = _outAndBack(_decode(_poly(r.first)), wp);
      if (spur == null) return r.first;
      wp = spur;
    }
    return null;
  }

  // ---------------- geometry helpers ([lat, lng]) ----------------
  static int _secs(Map<String, dynamic> r) =>
      (r["legs"][0]["duration"]["value"] as num).toInt();
  static int _meters(Map<String, dynamic> r) =>
      (r["legs"][0]["distance"]["value"] as num).toInt();
  static String _poly(Map<String, dynamic> r) =>
      r["overview_polyline"]["points"] as String;

  static double _dist(List<double> a, List<double> b) {
    const rr = 6371000.0;
    final dLat = (b[0] - a[0]) * math.pi / 180;
    final dLng = (b[1] - a[1]) * math.pi / 180;
    final h =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a[0] * math.pi / 180) *
            math.cos(b[0] * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * rr * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  /// Google / OSRM encoded polyline -> [lat, lng] points.
  static List<List<double>> _decode(String s) {
    final out = <List<double>>[];
    int i = 0, lat = 0, lng = 0;
    while (i < s.length) {
      int b, shift = 0, res = 0;
      do {
        b = s.codeUnitAt(i++) - 63;
        res |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && i < s.length);
      lat += (res & 1) != 0 ? ~(res >> 1) : (res >> 1);
      shift = 0;
      res = 0;
      if (i >= s.length) break;
      do {
        b = s.codeUnitAt(i++) - 63;
        res |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && i < s.length);
      lng += (res & 1) != 0 ? ~(res >> 1) : (res >> 1);
      out.add([lat / 1e5, lng / 1e5]);
    }
    return out;
  }

  /// Points every [step] metres along the line.
  static List<List<double>> _sample(List<List<double>> g, double step) {
    if (g.isEmpty) return [];
    final out = <List<double>>[g.first];
    double carry = 0;
    for (int i = 1; i < g.length; i++) {
      final seg = _dist(g[i - 1], g[i]);
      if (seg == 0) continue;
      double pos = step - carry;
      while (pos <= seg) {
        final f = pos / seg;
        out.add([
          g[i - 1][0] + (g[i][0] - g[i - 1][0]) * f,
          g[i - 1][1] + (g[i][1] - g[i - 1][1]) * f,
        ]);
        pos += step;
      }
      carry = (carry + seg) % step;
    }
    return out;
  }

  /// Direction (east, north in metres) of the line around sample [i].
  static List<double> _direction(List<List<double>> s, int i) {
    final a = s[math.max(0, i - 2)];
    final b = s[math.min(s.length - 1, i + 2)];
    final cosLat = math.cos(a[0] * math.pi / 180);
    return [(b[1] - a[1]) * 111320 * cosLat, (b[0] - a[0]) * 110540];
  }

  /// Point [m] metres to the LEFT (m > 0) or RIGHT (m < 0) of direction.
  static List<double> _offset(List<double> p, List<double> dir, double m) {
    final len = math.sqrt(dir[0] * dir[0] + dir[1] * dir[1]);
    if (len == 0) return p;
    final px = -dir[1] / len, py = dir[0] / len; // perpendicular (left)
    final cosLat = math.cos(p[0] * math.pi / 180);
    return [p[0] + py * m / 110540, p[1] + px * m / (111320 * cosLat)];
  }

  /// Start of an "out-and-back" detour near [w] (the route drives down a
  /// road and returns the same way), or null if the route is clean.
  static List<double>? _outAndBack(List<List<double>> g, List<double> w) {
    final p = _sample(g, 20);
    for (int i = 0; i < p.length; i++) {
      if (_dist(p[i], w) > 800) continue;
      for (int j = p.length - 1; j > i + 8; j--) {
        if (_dist(p[i], p[j]) > 15) continue;
        bool back = true;
        for (int k = 1; k <= 3; k++) {
          if (i + k >= j - k || _dist(p[i + k], p[j - k]) > 20) {
            back = false;
            break;
          }
        }
        if (back) return p[i];
      }
    }
    return null;
  }

  /// Share of route [a] that runs on route [b] (0..1).
  static double _overlap(List<List<double>> a, List<List<double>> b) {
    double step(List<List<double>> points) {
      var length = 0.0;
      for (var i = 1; i < points.length; i++) {
        length += _dist(points[i - 1], points[i]);
      }
      return math.max(60.0, length / 1500);
    }

    final sa = _sample(a, step(a)), sb = _sample(b, step(b));
    if (sa.isEmpty) return 1;
    int n = 0;
    for (final p in sa) {
      if (sb.any((q) => _dist(p, q) < 40)) n++;
    }
    return n / sa.length;
  }

  Future<List<Map<String, dynamic>>> _osrmCall(
    List<List<double>> points,
    bool alternatives, [
    Duration timeout = _httpTimeout,
  ]) async {
    try {
      final coords = points.map((p) => "${p[1]},${p[0]}").join(";");
      final url =
          "https://router.project-osrm.org/route/v1/driving/$coords"
          "?overview=full&geometries=polyline"
          "${alternatives ? "&alternatives=3" : ""}";
      final r = await http
          .get(
            Uri.parse(url),
            headers: {"User-Agent": "SafeCity-FYP/1.0 (Flutter app)"},
          )
          .timeout(timeout);
      if (r.statusCode != 200) {
        debugPrint("OSRM HTTP ${r.statusCode}");
        return [];
      }
      final data = jsonDecode(r.body);
      if (data["code"] != "Ok") return [];
      final out = <Map<String, dynamic>>[];
      for (final x in (data["routes"] as List?) ?? []) {
        final route = _route(
          (x["geometry"] ?? "").toString(),
          (x["distance"] as num?)?.round() ?? 0,
          (x["duration"] as num?)?.ceil() ?? 0,
        );
        if (_usableRoute(route)) {
          route['provider'] = 'osrm';
          out.add(route);
        }
      }
      return out;
    } catch (e) {
      debugPrint("OSRM error: ${e.runtimeType}");
      return [];
    }
  }
}
