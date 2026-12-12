import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/route_demo_policy.dart';
import 'package:safecity/services/route_guard.dart';

void main() {
  final route = <List<double>>[
    [34.0, 73.0],
    [34.2, 73.0],
  ];
  final me = RouteGuard.pointAlong(route, 500);
  IncidentModel report(double distance, {bool resolved = false}) {
    final p = RouteGuard.pointAlong(route, 500 + distance);
    return IncidentModel(
      id: 'test-$distance',
      reportId: 'test-$distance',
      category: 'Fire',
      description: 'Synthetic test only',
      latitude: p[0],
      longitude: p[1],
      address: '',
      gpsAccuracy: 5,
      imageUrl: '',
      status: 'Verified',
      resolved: resolved,
    );
  }

  for (final distance in [100.0, 400.0, 1000.0, 5000.0, 10000.0]) {
    test('RouteGuard detects an active hazard $distance m ahead', () {
      final incident = report(distance);
      final hazard = RouteGuard.hazardAhead(
        route: route,
        me: me,
        activeIncidents: [incident],
      );
      expect(hazard?.incident.id, incident.id);
      expect(hazard!.metersAhead, closeTo(distance, 1));
    });
  }

  test('Multiple hazards: closest first, then next after clearance', () {
    final close = report(400);
    final far = report(5000);
    expect(
      RouteGuard.hazardAhead(
        route: route,
        me: me,
        activeIncidents: [far, close],
      )?.incident.id,
      close.id,
    );
    expect(
      RouteGuard.hazardAhead(
        route: route,
        me: me,
        activeIncidents: [far, close.withResolved(true)],
      )?.incident.id,
      far.id,
    );
    expect(RouteGuard.avoidsAll(route, [far, close]), isFalse);
  });

  test('Custom distance input supports batch and rejects malformed values', () {
    expect(RouteDemoPolicy.parseDistances('400, 1000, 5000'), [
      400.0,
      1000.0,
      5000.0,
    ]);
    for (final input in [
      '',
      'NaN',
      'Infinity',
      '-30',
      '29',
      '400,',
      '400,400',
      'abc',
    ]) {
      expect(RouteDemoPolicy.parseDistances(input), isNull, reason: input);
    }
  });

  test('Placement rejects out-of-route batches and enforces incident cap', () {
    List<double>? targets(List<double> values, {int existing = 0}) =>
        RouteDemoPolicy.targets(
          distances: values,
          from: 500,
          routeLength: 6000,
          existingCount: existing,
        );
    expect(targets([400, 1000, 5000]), [900.0, 1500.0, 5500.0]);
    expect(targets([5500]), [6000.0]);
    expect(targets([400, 5501]), isNull);
    expect(targets([400, 1000], existing: 11), isNull);
    expect(targets([double.nan]), isNull);
    expect(targets([400, 400]), isNull);
  });
}
