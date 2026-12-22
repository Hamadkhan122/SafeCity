import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/route_demo_policy.dart';
import 'package:safecity/services/route_guard.dart';

void main() {
  final route = <List<double>>[
    [34, 73],
    [34.02, 73],
  ];
  final me = RouteGuard.pointAlong(route, 100);
  IncidentModel incident(
    String id,
    String category,
    double meters, {
    bool test = false,
  }) {
    final p = RouteGuard.pointAlong(route, 100 + meters);
    return IncidentModel(
      id: id,
      reportId: id,
      category: category,
      description: '',
      latitude: p[0],
      longitude: p[1],
      address: '',
      gpsAccuracy: 5,
      imageUrl: '',
      status: 'Verified',
      isTest: test,
      createdAt: DateTime.now(),
    );
  }

  for (final category in [
    'Fire',
    'Accident',
    'Fight',
    'Harassment',
    'Road Damage',
  ]) {
    test(
      'Simulation preserves selected $category despite closer real road damage',
      () {
        final real = incident('real-road', 'Road Damage', 50);
        final demo = incident('local-test-1', category, 400, test: true);
        final legacy = incident('legacy-test', 'Road Damage', 30, test: true);
        final evidence = RouteDemoPolicy.routeEvidence([
          real,
          demo,
          legacy,
        ], simulating: true);
        final hazard = RouteGuard.hazardAhead(
          route: route,
          me: me,
          activeIncidents: evidence,
        );
        expect(hazard?.incident.id, demo.id);
        expect(
          RouteDemoPolicy.hazardLabel(hazard!.incident, hazard.metersAhead),
          'TEST · $category reported 400 m ahead',
        );
      },
    );
  }

  test(
    'Normal navigation retains real reports and excludes all test reports',
    () {
      final real = incident('real-road', 'Road Damage', 100);
      final demo = incident('local-test-2', 'Fire', 30, test: true);
      expect(RouteDemoPolicy.routeEvidence([demo, real], simulating: false), [
        real,
      ]);
      expect(
        RouteDemoPolicy.hazardLabel(real, 1500),
        'Road Damage reported 1.5 km ahead',
      );
    },
  );
}
