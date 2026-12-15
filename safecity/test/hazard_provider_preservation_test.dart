import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecity/services/directions_service.dart';
import 'package:safecity/services/geoapify_routing.dart';

Map<String, dynamic> route(List<List<double>> points, int seconds) => {
  'overview_polyline': {'points': GeoapifyRouting.encodePolyline(points)},
  'legs': [
    {
      'distance': {'value': 2000, 'text': '2 km'},
      'duration': {'value': seconds, 'text': '$seconds s'},
    },
  ],
};

void main() {
  test(
    'hazard preview preserves raw Google options without an OSRM wait',
    () async {
      var calls = 0;
      final a = [34.1, 73.2], b = [34.1, 73.21];
      final result = await http.runWithClient(
        () => DirectionsService(geoapifyApiKey: '').getDirections(
          originLat: a[0],
          originLng: a[1],
          destLat: b[0],
          destLng: b[1],
          alternatives: true,
          avoid: [
            [34.1, 73.205],
          ],
          hazardPreview: true,
        ),
        () => MockClient((r) async {
          calls++;
          expect(r.url.host, 'maps.googleapis.com');
          return http.Response(
            jsonEncode({
              'status': 'OK',
              'routes': [
                route([a, b], 300),
                route([
                  a,
                  [34.1002, 73.205],
                  b,
                ], 750),
                route([
                  a,
                  [34.1003, 73.205],
                  b,
                ], 1200),
              ],
            }),
            200,
          );
        }),
      );
      expect(calls, 1);
      expect(result!['routes'], hasLength(3));
      expect(
        (result['routes'] as List).every(
          (r) => r['provider'] == 'google_directions',
        ),
        isTrue,
      );
    },
  );
}
