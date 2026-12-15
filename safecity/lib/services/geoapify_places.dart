import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Direct-client beta integration. A compiled API key is not a secret.
class GeoapifyPlaces {
  GeoapifyPlaces({String? apiKey, http.Client? client})
    : _key = apiKey ?? const String.fromEnvironment('GEOAPIFY_API_KEY'),
      _client = client;

  final String _key;
  final http.Client? _client;
  static const configured = String.fromEnvironment('GEOAPIFY_API_KEY') != '';
  static const categories = {
    'police': 'service.police',
    'hospital': 'healthcare.hospital',
    'fire_station': 'service.fire_station',
  };
  final _details = <String, Map<String, dynamic>>{};
  final _search = <String, ({DateTime time, List<dynamic> values})>{};
  final _nearby = <String, ({DateTime time, List<dynamic> values})>{};
  DateTime? _blockedUntil;

  Future<List<dynamic>> _features(
    String path,
    Map<String, String> params,
  ) async {
    if (_key.trim().isEmpty) throw StateError('Geoapify key not configured');
    if (_blockedUntil?.isAfter(DateTime.now()) ?? false) {
      throw StateError('Geoapify temporarily unavailable');
    }
    final uri = Uri.https('api.geoapify.com', path, {
      ...params,
      'apiKey': _key,
    });
    final r = await (_client?.get(uri) ?? http.get(uri)).timeout(
      const Duration(seconds: 6),
    );
    if (r.statusCode != 200) {
      debugPrint('Geoapify $path HTTP ${r.statusCode}');
      if ([401, 403, 429].contains(r.statusCode)) {
        _blockedUntil = DateTime.now().add(const Duration(seconds: 60));
      }
      throw StateError('Geoapify request unavailable');
    }
    final data = jsonDecode(r.body);
    if (data is! Map || data['features'] is! List) {
      throw const FormatException('Invalid Geoapify feature collection');
    }
    return data['features'] as List;
  }

  static String _text(Object? value) => value is String ? value.trim() : '';
  static bool _coords(Object? lat, Object? lng) =>
      lat is num &&
      lng is num &&
      lat.isFinite &&
      lng.isFinite &&
      lat.abs() <= 90 &&
      lng.abs() <= 180;

  Map<String, dynamic>? _convert(dynamic feature, {String? type}) {
    if (feature is! Map || feature['properties'] is! Map) return null;
    final p = feature['properties'] as Map;
    final id = _text(p['place_id']);
    final lat = p['lat'], lng = p['lon'];
    if (id.isEmpty || !_coords(lat, lng)) return null;
    final name = _text(p['name']);
    final address = _text(p['formatted']);
    final line = _text(p['address_line1']);
    if (type != null) {
      final category = categories[type];
      final tags = p['categories'];
      if (tags is! List || !tags.contains(category)) return null;
      // Exclude clearly military facilities mislabeled as police in source data.
      // This conservative heuristic is not a verification of public access.
      if (type == 'police') {
        final label = name.isNotEmpty ? name : line;
        if (RegExp(
              r'\b(army|military|milit(a|l)ary|cantonment mess|topo school)\b',
              caseSensitive: false,
            ).hasMatch(label) &&
            !RegExp(r'\bpolice\b', caseSensitive: false).hasMatch(label)) {
          return null;
        }
      }
    }
    final title = name.isNotEmpty ? name : (line.isNotEmpty ? line : address);
    if (title.isEmpty) return null;
    final latitude = (lat as num).toDouble();
    final longitude = (lng as num).toDouble();
    final contact = p['contact'];
    final phone = contact is Map ? _text(contact['phone']) : '';
    final result = <String, dynamic>{
      'place_id': 'geo_$id',
      'name': title,
      'description': address.isNotEmpty ? address : title,
      'vicinity': address,
      'formatted_address': address,
      'lat': latitude,
      'lng': longitude,
      'geometry': {
        'location': {'lat': latitude, 'lng': longitude},
      },
      if (phone.isNotEmpty) 'formatted_phone_number': phone,
    };
    _details[result['place_id'] as String] = result;
    if (_details.length > 512) _details.remove(_details.keys.first);
    return result;
  }

  static double _distance(double a, double b, double c, double d) {
    final lat = (c - a) * math.pi / 180, lng = (d - b) * math.pi / 180;
    final h =
        math.pow(math.sin(lat / 2), 2) +
        math.cos(a * math.pi / 180) *
            math.cos(c * math.pi / 180) *
            math.pow(math.sin(lng / 2), 2);
    return 6371000 * 2 * math.asin(math.sqrt(h.clamp(0.0, 1.0)));
  }

  Future<List<dynamic>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return [];
    final cacheKey = q.toLowerCase();
    final cached = _search[cacheKey];
    if (cached != null &&
        DateTime.now().difference(cached.time) < const Duration(minutes: 2)) {
      return cached.values;
    }
    final params = {
      'text': q,
      'lang': 'en',
      'bias': 'countrycode:pk',
      'limit': '8',
      'format': 'geojson',
    };
    var features = await _features('/v1/geocode/autocomplete', params);
    if (features.isEmpty) {
      features = await _features('/v1/geocode/search', params);
    }
    final seen = <String>{};
    final results = <dynamic>[];
    for (final f in features) {
      final p = _convert(f);
      if (p != null && seen.add(p['place_id'] as String)) results.add(p);
    }
    if (features.isNotEmpty && results.isEmpty) {
      throw const FormatException('No usable Geoapify search features');
    }
    _search[cacheKey] = (time: DateTime.now(), values: results);
    if (_search.length > 128) _search.remove(_search.keys.first);
    debugPrint('Geoapify search results: ${results.length}');
    return results;
  }

  Future<List<dynamic>> nearby(
    double lat,
    double lng,
    String type,
    int radius,
  ) async {
    final category = categories[type];
    if (category == null ||
        !_coords(lat, lng) ||
        radius <= 0 ||
        radius > 50000) {
      throw ArgumentError('Invalid nearby request');
    }
    final key = '$type:$lat:$lng:$radius';
    final cached = _nearby[key];
    if (cached != null &&
        DateTime.now().difference(cached.time) < const Duration(minutes: 5)) {
      return cached.values;
    }
    final features = await _features('/v2/places', {
      'categories': category,
      'filter': 'circle:$lng,$lat,$radius',
      'bias': 'proximity:$lng,$lat',
      'limit': '20',
    });
    final seen = <String>{};
    final results = <Map<String, dynamic>>[];
    double distance(Map<String, dynamic> p) =>
        _distance(lat, lng, p['lat'] as double, p['lng'] as double);
    for (final f in features) {
      final p = _convert(f, type: type);
      if (p != null &&
          distance(p) <= radius &&
          seen.add(p['place_id'] as String)) {
        results.add(p);
      }
    }
    results.sort((a, b) => distance(a).compareTo(distance(b)));
    _nearby[key] = (time: DateTime.now(), values: results);
    if (_nearby.length > 64) _nearby.remove(_nearby.keys.first);
    debugPrint('Geoapify nearby $type results: ${results.length}');
    return results;
  }

  Future<Map<String, dynamic>?> details(String id) async {
    if (!id.startsWith('geo_')) return null;
    final cached = _details[id];
    if (cached != null) return cached;
    // Search/nearby already return coordinates. If evicted, recover by provider id.
    try {
      final features = await _features('/v2/place-details', {
        'id': id.substring(4),
      });
      for (final f in features) {
        final p = _convert(f);
        if (p != null && p['place_id'] == id) return p;
      }
    } catch (e) {
      debugPrint('Geoapify details unavailable: ${e.runtimeType}');
    }
    return null;
  }
}
