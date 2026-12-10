import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecity/services/geoapify_routing.dart';
import 'package:safecity/services/directions_service.dart';

Map<String, dynamic> feature(
  List<dynamic> lines, {
  num distance = 1000,
  num time = 120,
}) => {
  'properties': {'distance': distance, 'time': time},
  'geometry': {'type': 'MultiLineString', 'coordinates': lines},
};
http.Response ok(List<dynamic> features) =>
    http.Response(jsonEncode({'features': features}), 200);

void main() {
  test('precision-5 encoding matches known polyline example', () {
    expect(
      GeoapifyRouting.encodePolyline([
        [38.5, -120.2],
        [40.7, -120.95],
        [43.252, -126.453],
      ]),
      '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
    );
  });
  test(
    'GeoJSON coordinates and multi-leg route convert to classic contract',
    () {
      final route = GeoapifyRouting.parseFeature(
        feature(
          [
            [
              [-120.2, 38.5],
              [-120.95, 40.7],
            ],
            [
              [-120.95, 40.7],
              [-126.453, 43.252],
            ],
          ],
          distance: 1234.4,
          time: 120.2,
        ),
      );
      expect(
        route?['overview_polyline']['points'],
        '_p~iF~ps|U_ulLnnqC_mqNvxq`@',
      );
      expect(route?['legs'][0]['distance']['value'], 1234);
      expect(route?['legs'][0]['duration']['value'], 121);
    },
  );
  test(
    'reject disconnected or malformed geometry and nonpositive duration',
    () {
      expect(
        GeoapifyRouting.parseFeature(
          feature([
            [
              [73.2, 34.1],
              [73.21, 34.1],
            ],
            [
              [73.3, 34.2],
              [73.4, 34.2],
            ],
          ]),
        ),
        isNull,
      );
      expect(
        GeoapifyRouting.parseFeature(
          feature([
            [
              [73.2, 34.1],
              [73.21, 999],
            ],
          ]),
        ),
        isNull,
      );
      expect(
        GeoapifyRouting.parseFeature(
          feature([
            [
              [73.2, 34.1],
              [73.21, 34.1],
            ],
          ], time: 0),
        ),
        isNull,
      );
    },
  );
  test('avoid request uses latitude longitude and metric GeoJSON', () async {
    final routing = GeoapifyRouting(
      apiKey: 'test-key',
      client: MockClient((r) async {
        expect(r.url.host, 'api.geoapify.com');
        expect(r.url.path, '/v1/routing');
        expect(r.url.queryParameters['waypoints'], '34.1,73.2|34.2,73.3');
        expect(r.url.queryParameters['avoid'], 'location:34.15,73.25');
        expect(r.url.queryParameters['type'], 'short');
        expect(r.url.queryParameters['units'], 'metric');
        return ok([
          feature([
            [
              [73.2, 34.1],
              [73.3, 34.2],
            ],
          ]),
        ]);
      }),
    );
    expect(
      await routing.request(
        [34.1, 73.2],
        [34.2, 73.3],
        type: 'short',
        avoid: [
          [34.15, 73.25],
        ],
      ),
      hasLength(1),
    );
  });
  test('failed authorization is not a route and enters cooldown', () async {
    var calls = 0;
    final routing = GeoapifyRouting(
      apiKey: 'test-key',
      client: MockClient((r) async {
        calls++;
        return http.Response('{}', 401);
      }),
    );
    expect(await routing.request([34.1, 73.2], [34.2, 73.3]), isEmpty);
    expect(await routing.request([34.1, 73.2], [34.2, 73.3]), isEmpty);
    expect(calls, 1);
  });
  test(
    'configured service returns distinct routes and removes duplicates',
    () async {
      final types = <String>[];
      final service = DirectionsService(
        geoapifyApiKey: 'test-key',
        geoapifyClient: MockClient((r) async {
          final type = r.url.queryParameters['type']!;
          types.add(type);
          if (type == 'short') {
            return ok([
              feature([
                [
                  [73.2, 34.1],
                  [73.2, 34.11],
                  [73.21, 34.11],
                ],
              ], time: 100),
            ]);
          }
          return ok([
            feature([
              [
                [73.2, 34.1],
                [73.21, 34.1],
                [73.21, 34.11],
              ],
            ], time: 110),
          ]);
        }),
      );
      final result = await service.getDirections(
        originLat: 34.1,
        originLng: 73.2,
        destLat: 34.11,
        destLng: 73.21,
        alternatives: true,
      );
      expect(types, unorderedEquals(['balanced', 'short', 'less_maneuvers']));
      final routes = result!['routes'] as List;
      expect(routes, hasLength(2));
      expect(routes.first['legs'][0]['duration']['value'], 100);
      expect(routes.every((r) => r['provider'] == 'geoapify'), isTrue);
    },
  );

  test('hazard-clear route survives ordinary detour limit', () async {
    final service = DirectionsService(
      geoapifyApiKey: 'test-key',
      geoapifyClient: MockClient((r) async {
        if (r.url.queryParameters.containsKey('avoid')) {
          return ok([
            feature([
              [
                [73.2, 34.1],
                [73.2, 34.103],
                [73.21, 34.103],
                [73.21, 34.1],
              ],
            ], time: 900),
          ]);
        }
        return ok([
          feature([
            [
              [73.2, 34.1],
              [73.21, 34.1],
            ],
          ], time: 120),
        ]);
      }),
    );
    final result = await service.getDirections(
      originLat: 34.1,
      originLng: 73.2,
      destLat: 34.1,
      destLng: 73.21,
      alternatives: true,
      avoid: [
        [34.1, 73.205],
      ],
    );
    final routes = result!['routes'] as List;
    expect(routes, hasLength(2));
    expect(routes.first['legs'][0]['duration']['value'], 120);
    expect(routes.last['legs'][0]['duration']['value'], 900);
    expect(routes.every((r) => r['provider'] == 'geoapify'), isTrue);
  });

  test('normal over-budget alternative remains excluded', () async {
    final service = DirectionsService(
      geoapifyApiKey: 'test-key',
      geoapifyClient: MockClient((r) async {
        final type = r.url.queryParameters['type'];
        if (type == 'short') {
          return ok([
            feature([
              [
                [73.2, 34.1],
                [73.2, 34.103],
                [73.21, 34.103],
                [73.21, 34.1],
              ],
            ], time: 200),
          ]);
        }
        if (type == 'less_maneuvers') {
          return ok([
            feature([
              [
                [73.2, 34.1],
                [73.2, 34.106],
                [73.21, 34.106],
                [73.21, 34.1],
              ],
            ], time: 900),
          ]);
        }
        return ok([
          feature([
            [
              [73.2, 34.1],
              [73.21, 34.1],
            ],
          ], time: 120),
        ]);
      }),
    );
    final result = await service.getDirections(
      originLat: 34.1,
      originLng: 73.2,
      destLat: 34.1,
      destLng: 73.21,
      alternatives: true,
    );
    final routes = result!['routes'] as List;
    expect(routes.map((r) => r['legs'][0]['duration']['value']), [120, 200]);
  });
}
