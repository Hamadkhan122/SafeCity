import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'geoapify_places.dart';

/// Places: search, place details, nearby police / hospital / fire station.
///
/// When GEOAPIFY_API_KEY is supplied, Geoapify handles search, details and nearby.
/// Without it, the existing providers remain available.
/// Legacy order:
///   1. Google Places (classic)  -> if refused (billing / legacy API off)
///   2. Google Places (New)      -> if refused
///   3. OpenStreetMap — FREE, no API key, no credit card:
///        search  : Photon (debug and release)
///        nearby  : Overpass API
/// Refused providers have a short retry cooldown; autocomplete prefers
/// the last successful provider. Results are always converted to
/// the classic Google shape, so the screens don't change.
class PlacesService {
  static final _geo = GeoapifyPlaces();
  static const String apiKey = "AIzaSyAU3UxNT9xlSea9G3iDbIYBDJDqGojSU5s";
  static const _newBase = "https://places.googleapis.com/v1";
  static const _osmHeaders = {"User-Agent": "SafeCity-FYP/1.0 (Flutter app)"};

  static DateTime? _legacyRetryAfter;
  static DateTime? _newRetryAfter;
  static bool _preferNewSearch = true;
  static bool get _legacyBlocked =>
      _legacyRetryAfter?.isAfter(DateTime.now()) ?? false;
  static bool get _newBlocked =>
      _newRetryAfter?.isAfter(DateTime.now()) ?? false;

  /// OpenStreetMap places by id (no "details" API needed for them).
  static final Map<String, Map<String, dynamic>> _osmCache = {};

  static Map<String, String> _newHeaders(String fieldMask) => {
    "Content-Type": "application/json",
    "X-Goog-Api-Key": apiKey,
    "X-Goog-FieldMask": fieldMask,
  };

  static void _legacyFailed(String where, dynamic data) {
    debugPrint('$where Google status: ${data["status"]}');
    if (data["status"] == "REQUEST_DENIED" ||
        data["status"] == "OVER_QUERY_LIMIT") {
      _legacyRetryAfter = DateTime.now().add(const Duration(minutes: 2));
    }
  }

  static void _newFailed(String where, http.Response r) {
    var reason = '';
    try {
      final error = jsonDecode(r.body)['error'];
      final details = error?['details'];
      if (details is List) {
        for (final detail in details) {
          final candidate = detail is Map ? detail['reason'] : null;
          if (candidate is String &&
              RegExp(r'^[A-Z_0-9]+$').hasMatch(candidate)) {
            reason = candidate;
            break;
          }
        }
      }
      final status = error?['status'];
      if (reason.isEmpty &&
          status is String &&
          RegExp(r'^[A-Z_0-9]+$').hasMatch(status)) {
        reason = status;
      }
    } catch (_) {}
    debugPrint('$where Google (New) ${r.statusCode} $reason');
    if (r.statusCode == 403 || r.statusCode == 429) {
      _newRetryAfter = DateTime.now().add(const Duration(minutes: 2));
    }
  }

  /// Google (New) place -> classic shape.
  static Map<String, dynamic> _fromNew(Map<String, dynamic> p) {
    final loc = p["location"] ?? {};
    return {
      "place_id": p["id"],
      "name": p["displayName"]?["text"] ?? "",
      "vicinity": p["shortFormattedAddress"] ?? p["formattedAddress"] ?? "",
      "formatted_address": p["formattedAddress"] ?? "",
      "formatted_phone_number": p["nationalPhoneNumber"],
      "rating": p["rating"],
      if (p["regularOpeningHours"] != null)
        "opening_hours": {"open_now": p["regularOpeningHours"]["openNow"]},
      "geometry": {
        "location": {"lat": loc["latitude"], "lng": loc["longitude"]},
      },
    };
  }

  // ===============================
  // Nearby Places — Police, Hospital, Fire Station
  // ===============================
  // Share an in-flight lookup between screens requesting the same area/type.
  static final Map<String, Future<List<dynamic>>> _nearbyJobs = {};

  Future<List<dynamic>> nearbyPlaces({
    required double latitude,
    required double longitude,
    required String type,
    int radius = 5000,
  }) async {
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180 ||
        radius <= 0 ||
        radius > 50000 ||
        !['police', 'hospital', 'fire_station'].contains(type)) {
      throw ArgumentError('Invalid emergency place search');
    }
    final key = '$type:$latitude:$longitude:$radius';
    final existing = _nearbyJobs[key];
    if (existing != null) return existing;
    final job = _loadNearby(latitude, longitude, type, radius);
    _nearbyJobs[key] = job;
    try {
      return await job;
    } finally {
      if (identical(_nearbyJobs[key], job)) _nearbyJobs.remove(key);
    }
  }

  Future<List<dynamic>> _loadNearby(
    double latitude,
    double longitude,
    String type,
    int radius,
  ) async {
    if (GeoapifyPlaces.configured) {
      try {
        return await _geo.nearby(latitude, longitude, type, radius);
      } catch (e) {
        debugPrint('Geoapify nearby unavailable: ${e.runtimeType}');
        throw StateError('Emergency place provider unavailable');
      }
    }
    var confirmedEmpty = false;
    // Try the modern API first, then the legacy API when needed.
    if (!_newBlocked) {
      try {
        final r = await http
            .post(
              Uri.parse('$_newBase/places:searchNearby'),
              headers: _newHeaders(
                'places.id,places.displayName,places.formattedAddress,'
                'places.shortFormattedAddress,places.location,'
                'places.nationalPhoneNumber,places.rating',
              ),
              body: jsonEncode({
                'includedTypes': [type],
                'maxResultCount': 20,
                'rankPreference': 'DISTANCE',
                'locationRestriction': {
                  'circle': {
                    'center': {'latitude': latitude, 'longitude': longitude},
                    'radius': radius.toDouble(),
                  },
                },
              }),
            )
            .timeout(const Duration(seconds: 4));
        if (r.statusCode == 200) {
          final places = (jsonDecode(r.body)['places'] as List?) ?? [];
          final result = places
              .map((p) => _fromNew(Map<String, dynamic>.from(p)))
              .toList();
          if (result.isNotEmpty) return result;
          confirmedEmpty = true;
        } else {
          _newFailed('nearbyPlaces', r);
        }
      } catch (e) {
        debugPrint('nearbyPlaces Google (New) error: ${e.runtimeType}');
      }
    }
    if (!_legacyBlocked) {
      try {
        final uri = Uri.https(
          'maps.googleapis.com',
          '/maps/api/place/nearbysearch/json',
          {
            'location': '$latitude,$longitude',
            'radius': '$radius',
            'type': type,
            'key': apiKey,
          },
        );
        final r = await http.get(uri).timeout(const Duration(seconds: 4));
        if (r.statusCode == 200) {
          final data = jsonDecode(r.body);
          if (data['status'] == 'OK' || data['status'] == 'ZERO_RESULTS') {
            final result = (data['results'] as List?) ?? [];
            if (result.isNotEmpty) return result;
            confirmedEmpty = true;
          } else {
            _legacyFailed('nearbyPlaces', data);
          }
        } else {
          debugPrint('nearbyPlaces Google legacy HTTP ${r.statusCode}');
        }
      } catch (e) {
        debugPrint('nearbyPlaces Google legacy error: ${e.runtimeType}');
      }
    }
    final osm = await _osmNearby(latitude, longitude, type, radius);
    if (osm != null) return osm;
    if (confirmedEmpty) return [];
    throw StateError('Emergency place providers unavailable');
  }

  // One Overpass request for all three emergency categories. No serial queue.
  // Cache only OSM data, not Google Places content. Include radius in the key.
  static final Map<String, Future<Map<String, List<dynamic>>?>> _osmJobs = {};
  static final Map<String, Map<String, List<dynamic>>> _osmNearbyCache = {};
  static final Map<String, DateTime> _osmNearbyTimes = {};

  Future<List<dynamic>?> _osmNearby(
    double lat,
    double lng,
    String type,
    int radius,
  ) async {
    final key = '$lat:$lng:$radius';
    final now = DateTime.now();
    _osmNearbyTimes.removeWhere((k, t) {
      final expired = now.difference(t) >= const Duration(minutes: 10);
      if (expired) _osmNearbyCache.remove(k);
      return expired;
    });
    final cached = _osmNearbyCache[key];
    if (cached != null) return cached[type] ?? [];
    final existing = _osmJobs[key];
    final job = existing ?? _overpassBatch(lat, lng, radius);
    if (existing == null) _osmJobs[key] = job;
    Map<String, List<dynamic>>? results;
    try {
      results = await job;
      if (results != null) {
        _osmNearbyCache[key] = results;
        _osmNearbyTimes[key] = DateTime.now();
        return results[type] ?? [];
      }
    } finally {
      if (identical(_osmJobs[key], job)) _osmJobs.remove(key);
    }
    // Only use Photon if both Overpass servers failed, not for every empty result.
    return _photonNearby(lat, lng, type, radius);
  }

  Future<Map<String, List<dynamic>>?> _overpassBatch(
    double lat,
    double lng,
    int radius,
  ) async {
    final around = '(around:$radius,$lat,$lng)';
    final query =
        '[out:json][timeout:7];('
        'nwr["amenity"="police"]$around;'
        'nwr["amenity"="hospital"]$around;'
        'nwr["healthcare"="hospital"]$around;'
        'nwr["amenity"="fire_station"]$around;'
        'nwr["emergency"="fire_station"]$around;'
        ');out center;';
    // Secondary public instance is a beta fallback, not a guaranteed SLA.
    for (final endpoint in [
      'https://overpass-api.de/api/interpreter',
      'https://overpass.private.coffee/api/interpreter',
    ]) {
      try {
        final uri = Uri.parse(endpoint);
        final r = await http
            .post(uri, headers: _osmHeaders, body: {'data': query})
            .timeout(const Duration(seconds: 8));
        if (r.statusCode != 200) {
          debugPrint('Overpass ${uri.host} HTTP ${r.statusCode}');
          continue;
        }
        final data = jsonDecode(r.body);
        final elements = data['elements'];
        if (elements is! List || data['remark'] != null) {
          debugPrint('Overpass ${uri.host} incomplete response');
          continue;
        }
        final groups = <String, List<dynamic>>{};
        for (final type in ['police', 'hospital', 'fire_station']) {
          final matched = elements.where((e) {
            final tags = e['tags'];
            if (tags is! Map) return false;
            return tags['amenity'] == type ||
                (type == 'hospital' && tags['healthcare'] == 'hospital') ||
                (type == 'fire_station' && tags['emergency'] == 'fire_station');
          }).toList();
          groups[type] = _withinRadius(
            _parseOverpass(jsonEncode({'elements': matched}), type),
            lat,
            lng,
            radius,
          );
        }
        debugPrint('Overpass ${uri.host} success');
        return groups;
      } catch (e) {
        debugPrint('Overpass error: ${e.runtimeType}');
      }
    }
    return null;
  }

  static double _distanceMeters(
    double lat,
    double lng,
    double pLat,
    double pLng,
  ) {
    final dLat = (pLat - lat) * math.pi / 180;
    final dLng = (pLng - lng) * math.pi / 180;
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(lat * math.pi / 180) *
            math.cos(pLat * math.pi / 180) *
            math.pow(math.sin(dLng / 2), 2);
    return 6371000.0 * 2.0 * math.asin(math.sqrt(a.clamp(0.0, 1.0)));
  }

  List<dynamic> _withinRadius(
    List<dynamic> values,
    double lat,
    double lng,
    int radius,
  ) {
    double distance(dynamic p) {
      final loc = p['geometry']?['location'];
      final a = loc?['lat'], b = loc?['lng'];
      if (a is! num ||
          b is! num ||
          !a.isFinite ||
          !b.isFinite ||
          a.abs() > 90 ||
          b.abs() > 180) {
        return double.infinity;
      }
      return _distanceMeters(lat, lng, a.toDouble(), b.toDouble());
    }

    final seen = <String>{};
    final out = values
        .where(
          (p) => distance(p) <= radius && seen.add(p['place_id'].toString()),
        )
        .toList();
    out.sort((a, b) => distance(a).compareTo(distance(b)));
    return out.take(25).toList();
  }

  Future<List<dynamic>?> _photonNearby(
    double lat,
    double lng,
    String type,
    int radius,
  ) async {
    final tag = type == "police"
        ? "amenity:police"
        : type == "hospital"
        ? "amenity:hospital"
        : "amenity:fire_station";
    final q = type == "police"
        ? "police station"
        : type == "hospital"
        ? "hospital"
        : "fire station rescue";
    try {
      final url =
          "https://photon.komoot.io/api/"
          "?q=${Uri.encodeQueryComponent(q)}&osm_tag=$tag"
          "&lat=$lat&lon=$lng&limit=15&lang=en";
      final r = await http
          .get(Uri.parse(url), headers: _osmHeaders)
          .timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) {
        debugPrint("Photon nearby HTTP ${r.statusCode}");
        return null;
      }
      final out = <Map<String, dynamic>>[];
      final features = jsonDecode(r.body)["features"];
      if (features is! List) return null;
      for (final f in features) {
        final c = f["geometry"]?["coordinates"];
        if (c is! List || c.length < 2) continue;
        final pLat = (c[1] as num).toDouble(), pLng = (c[0] as num).toDouble();
        if (_distanceMeters(lat, lng, pLat, pLng) > radius) continue;
        final pr = Map<String, dynamic>.from(f["properties"] ?? {});
        final id = "osm_${pr["osm_type"] ?? "x"}_${pr["osm_id"] ?? out.length}";
        final address = [
          pr["street"],
          pr["city"],
        ].where((x) => x != null && x.toString().isNotEmpty).join(", ");
        final place = <String, dynamic>{
          "place_id": id,
          "name": (pr["name"] ?? q).toString(),
          "vicinity": address,
          "formatted_address": address,
          "geometry": {
            "location": {"lat": pLat, "lng": pLng},
          },
        };
        _osmCache[id] = place;
        out.add(place);
      }
      return _withinRadius(out, lat, lng, radius);
    } catch (e) {
      debugPrint("Photon nearby error: ${e.runtimeType}");
      return null;
    }
  }

  List<dynamic> _parseOverpass(String body, String type) {
    final out = <Map<String, dynamic>>[];
    for (final e in (jsonDecode(body)["elements"] as List?) ?? []) {
      final pLat = (e["lat"] ?? e["center"]?["lat"]) as num?;
      final pLng = (e["lon"] ?? e["center"]?["lon"]) as num?;
      if (pLat == null || pLng == null) continue;
      final tags = Map<String, dynamic>.from(e["tags"] ?? {});
      final fallbackName = type == "police"
          ? "Police Station"
          : type == "hospital"
          ? "Hospital"
          : "Fire Station";
      final address = [
        tags["addr:street"],
        tags["addr:city"],
      ].where((x) => x != null && x.toString().isNotEmpty).join(", ");
      final id = "osm_${e["type"]}_${e["id"]}";
      final place = <String, dynamic>{
        "place_id": id,
        "name": (tags["name:en"] ?? tags["name"] ?? fallbackName).toString(),
        "vicinity": address,
        "formatted_address": address,
        "formatted_phone_number": tags["phone"] ?? tags["contact:phone"],
        "geometry": {
          "location": {"lat": pLat.toDouble(), "lng": pLng.toDouble()},
        },
      };
      _osmCache[id] = place;
      out.add(place);
    }
    return out;
  }

  // ===============================
  // Search Places — Autocomplete
  // ===============================
  static final Map<String, Future<List<dynamic>?>> _searchJobs = {};

  Future<List<dynamic>> searchPlaces(
    String query, {
    bool throwOnUnavailable = false,
  }) async {
    final q = query.trim();
    if (q.isEmpty) return [];
    final job = _searchJobs[q] ??= _searchProviders(q);
    try {
      final result = await job;
      if (result != null) return result;
      if (throwOnUnavailable) {
        throw StateError('Place search providers unavailable');
      }
      return [];
    } finally {
      if (identical(_searchJobs[q], job)) _searchJobs.remove(q);
    }
  }

  Future<List<dynamic>?> _searchProviders(String q) async {
    if (GeoapifyPlaces.configured) {
      try {
        return await _geo.search(q);
      } catch (e) {
        debugPrint('Geoapify search unavailable: ${e.runtimeType}');
        return null;
      }
    }
    // A successful empty result is not a network error. Avoid unnecessary fallback.
    final order = _preferNewSearch ? [true, false] : [false, true];
    for (final useNew in order) {
      if (useNew ? _newBlocked : _legacyBlocked) continue;
      try {
        if (useNew) {
          final r = await http
              .post(
                Uri.parse('$_newBase/places:autocomplete'),
                headers: {
                  'Content-Type': 'application/json',
                  'X-Goog-Api-Key': apiKey,
                },
                body: jsonEncode({'input': q, 'languageCode': 'en'}),
              )
              .timeout(const Duration(seconds: 5));
          if (r.statusCode == 200) {
            final out = <Map<String, dynamic>>[];
            for (final suggestion
                in (jsonDecode(r.body)['suggestions'] as List?) ?? []) {
              final prediction = suggestion['placePrediction'];
              if (prediction == null || prediction['placeId'] == null) continue;
              out.add({
                'place_id': prediction['placeId'],
                'description': prediction['text']?['text'] ?? '',
              });
            }
            _preferNewSearch = true;
            return out;
          }
          _newFailed('searchPlaces', r);
        } else {
          final uri = Uri.https(
            'maps.googleapis.com',
            '/maps/api/place/autocomplete/json',
            {'input': q, 'language': 'en', 'key': apiKey},
          );
          final r = await http.get(uri).timeout(const Duration(seconds: 5));
          if (r.statusCode == 200) {
            final data = jsonDecode(r.body);
            if (data['status'] == 'OK' || data['status'] == 'ZERO_RESULTS') {
              _preferNewSearch = false;
              return (data['predictions'] as List?) ?? [];
            }
            _legacyFailed('searchPlaces', data);
          } else {
            debugPrint('searchPlaces Google legacy HTTP ${r.statusCode}');
          }
        }
      } catch (e) {
        debugPrint('Places search error: ${e.runtimeType}');
      }
    }
    return _photon(q);
  }

  Future<List<dynamic>?> _photon(String q) async {
    try {
      // Worldwide search fallback; no hardcoded country or city.
      final url =
          "https://photon.komoot.io/api/"
          "?q=${Uri.encodeQueryComponent(q)}"
          "&limit=8&lang=en";
      final r = await http
          .get(Uri.parse(url), headers: _osmHeaders)
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) {
        debugPrint("Photon ${r.statusCode}");
        return null;
      }
      final out = <Map<String, dynamic>>[];
      final seen = <String>{};
      final features = jsonDecode(r.body)["features"];
      if (features is! List) return null;
      for (final f in features) {
        final pr = Map<String, dynamic>.from(f["properties"] ?? {});
        final c = f["geometry"]?["coordinates"];
        if (c is! List || c.length < 2) continue;
        final parts = <String>[];
        for (final k in [
          "name",
          "street",
          "district",
          "city",
          "county",
          "state",
        ]) {
          final v = (pr[k] ?? "").toString().trim();
          if (v.isNotEmpty && !parts.contains(v)) parts.add(v);
          if (parts.length == 3) break;
        }
        if (parts.isEmpty) continue;
        final country = (pr["country"] ?? "").toString().trim();
        if (country.isNotEmpty && !parts.contains(country)) parts.add(country);
        final desc = parts.join(", ");
        if (!seen.add(desc)) continue;
        out.add({
          "description": desc,
          "lat": (c[1] as num).toDouble(),
          "lng": (c[0] as num).toDouble(),
        });
      }
      return out;
    } catch (e) {
      debugPrint("Photon error: ${e.runtimeType}");
      return null;
    }
  }

  // ===============================
  // Place location / details
  // ===============================
  Future<Map<String, dynamic>?> getPlaceLocation(String placeId) =>
      getPlaceDetails(placeId);

  Future<Map<String, dynamic>?> getPlaceDetails(String placeId) async {
    if (placeId.startsWith('geo_')) return _geo.details(placeId);
    if (placeId.startsWith("osm_")) return _osmCache[placeId];
    if (GeoapifyPlaces.configured) return null;

    if (!_legacyBlocked) {
      try {
        final url =
            "https://maps.googleapis.com/maps/api/place/details/json"
            "?place_id=$placeId"
            "&fields=name,formatted_address,rating,formatted_phone_number,opening_hours,geometry"
            "&key=$apiKey";
        final r = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 8));
        if (r.statusCode == 200) {
          final data = jsonDecode(r.body);
          if (data["status"] == "OK") return data["result"];
          _legacyFailed("getPlaceDetails", data);
        }
      } catch (e) {
        debugPrint("getPlaceDetails error: ${e.runtimeType}");
      }
    }

    if (!_newBlocked) {
      try {
        final r = await http
            .get(
              Uri.parse("$_newBase/places/$placeId"),
              headers: _newHeaders(
                "id,displayName,formattedAddress,shortFormattedAddress,location,"
                "rating,nationalPhoneNumber,regularOpeningHours",
              ),
            )
            .timeout(const Duration(seconds: 8));
        if (r.statusCode == 200) {
          return _fromNew(Map<String, dynamic>.from(jsonDecode(r.body)));
        }
        _newFailed("getPlaceDetails", r);
      } catch (e) {
        debugPrint("getPlaceDetails (new) error: ${e.runtimeType}");
      }
    }
    return null;
  }
}
