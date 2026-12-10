import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/directions_service.dart';
import 'package:safecity/services/geoapify_routing.dart';
import 'package:safecity/services/safety_score_service.dart';

final straight = <List<double>>[
  [34.1, 73.2],
  [34.1, 73.21],
];
final blocked = <List<double>>[
  [34.1, 73.2],
  [34.1002, 73.205],
  [34.1, 73.21],
];
final clear = <List<double>>[
  [34.1, 73.2],
  [34.103, 73.2],
  [34.103, 73.21],
  [34.1, 73.21],
];
final hazards = <List<double>>[
  [34.1, 73.205],
];

Map<String, dynamic> classic(List<List<double>> path, int seconds) => {
  'overview_polyline': {'points': GeoapifyRouting.encodePolyline(path)},
  'legs': [
    {
      'distance': {'value': 1500, 'text': '1.5 km'},
      'duration': {'value': seconds, 'text': '$seconds s'},
    },
  ],
};

http.Response jsonResponse(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test(
    'Google multiple blocked routes still trigger detour search and preserve clear long route',
    () async {
      var osrmCalls = 0;
      final result = await http.runWithClient(
        () => DirectionsService(geoapifyApiKey: '').getDirections(
          originLat: 34.1,
          originLng: 73.2,
          destLat: 34.1,
          destLng: 73.21,
          alternatives: true,
          avoid: hazards,
        ),
        () => MockClient((r) async {
          if (r.url.host == 'maps.googleapis.com') {
            return jsonResponse({
              'status': 'OK',
              'routes': [classic(straight, 120), classic(blocked, 140)],
            });
          }
          if (r.url.host == 'router.project-osrm.org') {
            osrmCalls++;
            return jsonResponse({
              'code': 'Ok',
              'routes': [
                {
                  'geometry': GeoapifyRouting.encodePolyline(clear),
                  'distance': 2200,
                  'duration': 900,
                },
              ],
            });
          }
          fail('Unexpected provider ${r.url.host}');
        }),
      );
      final routes = result!['routes'] as List;
      expect(osrmCalls, greaterThan(0));
      expect(routes.any((r) => r['provider'] == 'google_directions'), isTrue);
      expect(
        routes.any(
          (r) =>
              r['provider'] == 'osrm' &&
              r['legs'][0]['duration']['value'] == 900,
        ),
        isTrue,
      );
    },
  );

  test('Google multiple normal routes do not trigger fallback', () async {
    var calls = 0;
    final result = await http.runWithClient(
      () => DirectionsService(geoapifyApiKey: '').getDirections(
        originLat: 34.1,
        originLng: 73.2,
        destLat: 34.1,
        destLng: 73.21,
        alternatives: true,
      ),
      () => MockClient((r) async {
        calls++;
        expect(r.url.host, 'maps.googleapis.com');
        return jsonResponse({
          'status': 'OK',
          'routes': [classic(straight, 120), classic(clear, 200)],
        });
      }),
    );
    expect(calls, 1);
    expect(result!['routes'], hasLength(2));
  });

  test('OSRM failure preserves Google route', () async {
    final result = await http.runWithClient(
      () => DirectionsService(geoapifyApiKey: '').getDirections(
        originLat: 34.1,
        originLng: 73.2,
        destLat: 34.1,
        destLng: 73.21,
        alternatives: true,
        avoid: hazards,
      ),
      () => MockClient((r) async {
        if (r.url.host == 'maps.googleapis.com') {
          return jsonResponse({
            'status': 'OK',
            'routes': [classic(straight, 120)],
          });
        }
        return http.Response('unavailable', 503);
      }),
    );
    expect(result!['routes'], hasLength(1));
    expect(result['routes'][0]['provider'], 'google_directions');
  });

  test(
    'independent active clearance prevents perfect score even when weighted risk rounds to 100',
    () {
      final hazard = IncidentModel(
        id: 'hazard',
        reportId: 'hazard',
        category: 'Road Damage',
        description: 'Test',
        latitude: 34.1,
        longitude: 73.205,
        address: '',
        gpsAccuracy: 5,
        imageUrl: '',
        status: 'Verified',
        createdAt: DateTime.now(),
      );
      final result = SafetyScoreService.scoreRoute(
        points: straight,
        incidents: [],
        activeHazards: [hazard],
      );
      expect(result.activeHazardCount, 1);
      expect(result.score, 99);
      final alternative = SafetyScoreService.scoreRoute(
        points: clear,
        incidents: [],
        activeHazards: [hazard],
      );
      expect(alternative.activeHazardCount, 0);
      expect(alternative.score, 100);
      final resolved = SafetyScoreService.scoreRoute(
        points: straight,
        incidents: [],
        activeHazards: [hazard.withResolved(true)],
      );
      expect(resolved.activeHazardCount, 0);
      expect(resolved.score, 100);
    },
  );
}
