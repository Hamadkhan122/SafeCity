import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Direct-client beta only. The compiled key is not a secret.
class GeoapifyRouting {
  GeoapifyRouting({String? apiKey, http.Client? client})
    : _key = apiKey ?? const String.fromEnvironment('GEOAPIFY_API_KEY'),
      _client = client;

  final String _key;
  final http.Client? _client;
  bool get configured => _key.trim().isNotEmpty;
  DateTime? _blockedUntil;

  static bool validPoint(List<double> p) =>
      p.length == 2 &&
      p[0].isFinite &&
      p[1].isFinite &&
      p[0].abs() <= 90 &&
      p[1].abs() <= 180;

  Future<List<Map<String, dynamic>>> request(
    List<double> origin,
    List<double> destination, {
    String type = 'balanced',
    List<List<double>> avoid = const [],
  }) async {
    if (!configured ||
        !validPoint(origin) ||
        !validPoint(destination) ||
        (_blockedUntil?.isAfter(DateTime.now()) ?? false)) {
      return [];
    }
    final hazards = avoid.where(validPoint).take(3).toList();
    final uri = Uri.https('api.geoapify.com', '/v1/routing', {
      'waypoints':
          '${origin[0]},${origin[1]}|${destination[0]},${destination[1]}',
      'mode': 'drive',
      'type': type,
      'format': 'geojson',
      'units': 'metric',
      if (hazards.isNotEmpty)
        'avoid': hazards.map((p) => 'location:${p[0]},${p[1]}').join('|'),
      'apiKey': _key,
    });
    try {
      final r = await (_client?.get(uri) ?? http.get(uri)).timeout(
        const Duration(seconds: 5),
      );
      if (r.statusCode != 200) {
        debugPrint('Geoapify routing HTTP ${r.statusCode}');
        if ([401, 403, 429].contains(r.statusCode)) {
          _blockedUntil = DateTime.now().add(const Duration(minutes: 1));
        }
        return [];
      }
      final data = jsonDecode(r.body);
      if (data is! Map || data['features'] is! List) return [];
      final routes = <Map<String, dynamic>>[];
      for (final feature in data['features'] as List) {
        final route = parseFeature(feature);
        if (route != null) routes.add(route);
      }
      debugPrint(
        'Geoapify routing $type${hazards.isEmpty ? '' : ' avoid'}: ${routes.length} route(s)',
      );
      return routes;
    } catch (e) {
      debugPrint('Geoapify routing unavailable: ${e.runtimeType}');
      return [];
    }
  }

  /// Convert [longitude, latitude] GeoJSON to the existing precision-5 contract.
  /// Reject disconnected segments instead of inventing straight-line roads.
  static Map<String, dynamic>? parseFeature(dynamic feature) {
    if (feature is! Map) return null;
    final p = feature['properties'], g = feature['geometry'];
    if (p is! Map || g is! Map) return null;
    final m = p['distance'], s = p['time'];
    if (m is! num ||
        s is! num ||
        !m.isFinite ||
        !s.isFinite ||
        m <= 0 ||
        s <= 0) {
      return null;
    }
    final coordinates = g['coordinates'];
    if (coordinates is! List) return null;
    final List<dynamic> lines;
    if (g['type'] == 'MultiLineString') {
      lines = coordinates;
    } else if (g['type'] == 'LineString') {
      lines = [coordinates];
    } else {
      return null;
    }
    final points = <List<double>>[];
    for (final line in lines) {
      if (line is! List || line.length < 2) return null;
      for (var i = 0; i < line.length; i++) {
        final c = line[i];
        if (c is! List || c.length < 2 || c[0] is! num || c[1] is! num) {
          return null;
        }
        final point = [(c[1] as num).toDouble(), (c[0] as num).toDouble()];
        if (!validPoint(point)) return null;
        if (points.isNotEmpty) {
          if (i == 0 && _distance(points.last, point) > 2) return null;
          if (points.last[0] == point[0] && points.last[1] == point[1]) {
            continue;
          }
        }
        points.add(point);
      }
    }
    if (points.length < 2) return null;
    final meters = m.round(), seconds = s.ceil();
    final minutes = (seconds / 60).ceil();
    return {
      'provider': 'geoapify',
      'overview_polyline': {'points': encodePolyline(points)},
      'legs': [
        {
          'distance': {
            'value': meters,
            'text': meters < 1000
                ? '$meters m'
                : '${(meters / 1000).toStringAsFixed(1)} km',
          },
          'duration': {
            'value': seconds,
            'text': minutes < 60
                ? '$minutes min'
                : '${minutes ~/ 60} hr ${minutes % 60} min',
          },
        },
      ],
    };
  }

  static double _distance(List<double> a, List<double> b) {
    final dy = (a[0] - b[0]) * math.pi / 180;
    final dx = (a[1] - b[1]) * math.pi / 180;
    final h =
        math.pow(math.sin(dy / 2), 2) +
        math.cos(a[0] * math.pi / 180) *
            math.cos(b[0] * math.pi / 180) *
            math.pow(math.sin(dx / 2), 2);
    return 6371000 * 2 * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  static String encodePolyline(List<List<double>> points) {
    final buffer = StringBuffer();
    var lastLat = 0, lastLng = 0;
    void write(int delta) {
      var v = delta < 0 ? ~(delta << 1) : delta << 1;
      while (v >= 0x20) {
        buffer.writeCharCode((0x20 | (v & 0x1f)) + 63);
        v >>= 5;
      }
      buffer.writeCharCode(v + 63);
    }

    for (final p in points) {
      final lat = (p[0] * 1e5).round(), lng = (p[1] * 1e5).round();
      write(lat - lastLat);
      write(lng - lastLng);
      lastLat = lat;
      lastLng = lng;
    }
    return buffer.toString();
  }
}
