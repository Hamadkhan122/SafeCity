import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/route_guard.dart';

void main() {
  // A straight, sparsely sampled route of about 1.1 km (synthetic geometry).
  final route = <List<double>>[
    [34.0, 73.0],
    [34.01, 73.0],
  ];
  IncidentModel report(
    String id,
    double lat, {
    double lng = 73.0,
    bool resolved = false,
  }) => IncidentModel(
    id: id,
    reportId: id,
    category: 'Accident',
    description: 'Local test fixture',
    latitude: lat,
    longitude: lng,
    address: '',
    gpsAccuracy: 5,
    imageUrl: '',
    status: 'Verified',
    resolved: resolved,
  );
  RouteHazard? hazard(
    List<double> me,
    List<IncidentModel> reports, {
    Set<String> ignore = const {},
  }) => RouteGuard.hazardAhead(
    route: route,
    me: me,
    activeIncidents: reports,
    ignoreIds: ignore,
  );

  test('Sparse route vertices do not hide a hazard between vertices', () {
    final h = hazard([34.006, 73.0], [report('ahead', 34.008)]);
    expect(h?.incident.id, 'ahead');
    expect(h!.metersAhead, closeTo(222, 2));
  });
  test('Already passed incident is not considered ahead', () {
    expect(hazard([34.006, 73.0], [report('behind', 34.004)]), isNull);
  });
  test('Very close hazard still warns, even below 30 metres', () {
    final h = hazard([34.006, 73.0], [report('near', 34.0061)]);
    expect(h?.metersAhead, closeTo(11, 1));
  });
  test('Incidents outside the corridor do not trigger warnings', () {
    expect(
      hazard([34.006, 73.0], [report('side', 34.008, lng: 73.002)]),
      isNull,
    );
  });
  test('Nearest active, non-dismissed hazard wins', () {
    final h = hazard(
      [34.002, 73.0],
      [
        report('cleared', 34.003, resolved: true),
        report('ignored', 34.004),
        report('far', 34.009),
        report('next', 34.005),
      ],
      ignore: {'ignored'},
    );
    expect(h?.incident.id, 'next');
  });
  test('Remaining route starts at projection, not nearest vertex', () {
    final remaining = RouteGuard.remainingRoute(route, [34.006, 73.0]);
    expect(remaining.first[0], closeTo(34.006, .000001));
    expect(RouteGuard.length(remaining), closeTo(445, 2));
  });
  test('Candidate must avoid all known active hazards', () {
    final detour = <List<double>>[
      [34.0, 73.0],
      [34.001, 73.003],
      [34.009, 73.003],
      [34.01, 73.0],
    ];
    final first = report('first', 34.005);
    final second = report('second', 34.007, lng: 73.003);
    expect(RouteGuard.avoidsAll(route, [first]), isFalse);
    expect(RouteGuard.avoidsAll(detour, [first]), isTrue);
    expect(RouteGuard.avoidsAll(detour, [first, second]), isFalse);
    expect(
      RouteGuard.avoidsAll(detour, [first, second.withResolved(true)]),
      isTrue,
    );
  });
  test('Off-route location is not projected as a reliable ahead hazard', () {
    expect(hazard([34.006, 73.003], [report('ahead', 34.008)]), isNull);
    expect(
      RouteGuard.distanceToRoute(route, [34.006, 73.003]),
      greaterThan(RouteGuard.offRouteMeters),
    );
  });
}
