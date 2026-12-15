import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/route_guard.dart';

void main() {
  final a = [34.0, 73.0];
  final b = [34.01, 73.0];
  final route = [
    a,
    [34.005, 73.0],
    b,
  ];
  bool current({
    List<List<double>>? path,
    List<double>? me,
    Duration age = Duration.zero,
  }) => RouteGuard.candidateCurrent(
    route: path ?? route,
    requestedOrigin: a,
    current: me ?? a,
    destination: b,
    age: age,
  );

  test(
    'fresh candidate starts near current position and reaches destination',
    () {
      expect(current(), isTrue);
      expect(current(me: [34.0002, 73.0]), isTrue);
    },
  );
  test(
    'stale, displaced, wrong destination and off-origin routes are rejected',
    () {
      expect(current(age: const Duration(seconds: 61)), isFalse);
      expect(current(me: [34.003, 73.0]), isFalse);
      expect(
        current(
          path: [
            a,
            [34.005, 73.0],
          ],
        ),
        isFalse,
      );
      expect(
        current(
          path: [
            [34.004, 73.0],
            a,
            b,
          ],
        ),
        isFalse,
      );
      expect(current(age: const Duration(seconds: -1)), isFalse);
    },
  );
  test('provider duplicate geometry is not a distinct alternative', () {
    expect(RouteGuard.sameCandidatePath(route, [a, b]), isTrue);
    expect(
      RouteGuard.sameCandidatePath(route, [
        a,
        [34.005, 73.003],
        b,
      ]),
      isFalse,
    );
    expect(RouteGuard.sameCandidatePath(route, [b, a]), isFalse);
  });
  test('simulation can project onto selected detour and continue forward', () {
    final detour = [
      a,
      [34.004, 73.003],
      b,
    ];
    final start = RouteGuard.project(detour, a)!;
    final next = RouteGuard.pointAlong(detour, start.alongMeters + 11);
    expect(next[1], greaterThan(a[1]));
    expect(RouteGuard.distanceToRoute(detour, next), lessThan(1));
  });
}
