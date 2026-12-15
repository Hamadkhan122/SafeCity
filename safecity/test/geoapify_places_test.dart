import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecity/services/geoapify_places.dart';

Map<String, dynamic> feature(
  String id,
  String name,
  double lat,
  double lon, {
  String? category,
}) => {
  'properties': {
    'place_id': id,
    'name': name,
    'formatted': '$name, Pakistan',
    'lat': lat,
    'lon': lon,
    if (category != null) 'categories': [category],
  },
};
http.Response response(List<Map<String, dynamic>> features) =>
    http.Response(jsonEncode({'features': features}), 200);

void main() {
  test(
    'search coordinates and classic place detail contract, cached',
    () async {
      var calls = 0;
      final service = GeoapifyPlaces(
        apiKey: 'test-key',
        client: MockClient((r) async {
          calls++;
          expect(r.url.path, '/v1/geocode/autocomplete');
          expect(r.url.queryParameters['bias'], 'countrycode:pk');
          return response([feature('a', 'Abbottabad', 34.14, 73.21)]);
        }),
      );
      final result = await service.search('Abbottabad');
      expect(result.single['place_id'], 'geo_a');
      expect(result.single['description'], 'Abbottabad, Pakistan');
      expect(
        (await service.details('geo_a'))?['geometry']['location']['lng'],
        73.21,
      );
      await service.search('Abbottabad');
      expect(calls, 1);
    },
  );
  test(
    'nearby uses v2 and excludes military lookalikes and out of radius',
    () async {
      final service = GeoapifyPlaces(
        apiKey: 'test-key',
        client: MockClient((r) async {
          expect(r.url.path, '/v2/places');
          expect(r.url.queryParameters['filter'], 'circle:73.21,34.14,5000');
          return response([
            feature(
              'a',
              'Police Station',
              34.141,
              73.21,
              category: 'service.police',
            ),
            feature(
              'b',
              'Baloch centre ARMY',
              34.141,
              73.21,
              category: 'service.police',
            ),
            feature(
              'c',
              'Far Police Station',
              35.0,
              73.21,
              category: 'service.police',
            ),
          ]);
        }),
      );
      final result = await service.nearby(34.14, 73.21, 'police', 5000);
      expect(result.map((p) => p['place_id']), ['geo_a']);
    },
  );
  test('successful empty fire results are not an error', () async {
    final service = GeoapifyPlaces(
      apiKey: 'test-key',
      client: MockClient((r) async => response([])),
    );
    expect(await service.nearby(34.14, 73.21, 'fire_station', 5000), isEmpty);
  });
  test('HTTP failure is not a confirmed empty list', () async {
    final service = GeoapifyPlaces(
      apiKey: 'test-key',
      client: MockClient((r) async => http.Response('{}', 401)),
    );
    await expectLater(service.search('Abbottabad'), throwsStateError);
  });
}
