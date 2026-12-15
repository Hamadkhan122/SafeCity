// SafeCity - Route Guard: live incident check while navigating
// =============================================================
// Committee requirement: "If an incident happens ON the safe route while
// the user is driving on it, the app must react at run time."
//
// Every time the incident list or the user's position changes during
// navigation, RouteGuard looks at the PART OF THE ROUTE STILL AHEAD and
// returns the nearest ACTIVE incident that is
//   - within [corridorMeters] (80 m) of the remaining route, and
//   - at or ahead of the user’s projected position (including close hazards).
// MapScreen then shows an alert and computes a new safe route from the
// user's CURRENT position that goes around it.
//
// Pure Dart (no Flutter / Firebase), so it can be unit-tested.

import 'dart:math' as math;

import '../models/incident_model.dart';

class RouteHazard {
  final IncidentModel incident;
  final double metersAhead; // along the route
  final double metersFromRoute; // sideways distance

  const RouteHazard(this.incident, this.metersAhead, this.metersFromRoute);
}

class RouteProjection {
  final int segment;
  final double fraction;
  final double alongMeters;
  final double sideMeters;
  const RouteProjection(
    this.segment,
    this.fraction,
    this.alongMeters,
    this.sideMeters,
  );
}

class RouteGuard {
  RouteGuard._();

  static const double corridorMeters = 80;
  static const double minAheadMeters = 30;
  static const double offRouteMeters = 120;

  /// Index of the route point closest to the user.
  static int nearestIndex(List<List<double>> route, List<double> me) {
    int best = 0;
    double bd = double.infinity;
    for (int i = 0; i < route.length; i++) {
      final d = dist(route[i], me);
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    return best;
  }

  /// A candidate must originate near the requested position, reach the same
  /// destination and still be usable from the latest position. Never reuse an
  /// old alternative solely because its polyline happens to pass nearby.
  static bool candidateCurrent({
    required List<List<double>> route,
    required List<double> requestedOrigin,
    required List<double> current,
    required List<double> destination,
    required Duration age,
  }) =>
      route.length >= 2 &&
      !age.isNegative &&
      age <= const Duration(seconds: 60) &&
      dist(requestedOrigin, current) <= offRouteMeters &&
      dist(route.first, requestedOrigin) <= corridorMeters &&
      dist(route.last, destination) <= offRouteMeters &&
      distanceToRoute(route, current) <= corridorMeters;

  /// Compare geometry, not provider text or ETA, when merging search results.
  /// The tight tolerance only removes substantially identical paths.
  static bool sameCandidatePath(List<List<double>> a, List<List<double>> b) {
    if (a.length < 2 || b.length < 2) return false;
    final al = length(a), bl = length(b);
    if (al <= 0 || bl <= 0 || (al - bl).abs() > math.max(al, bl) * .03) {
      return false;
    }
    if (dist(a.first, b.first) > 20 || dist(a.last, b.last) > 20) {
      return false;
    }
    for (var i = 0; i <= 16; i++) {
      if (distanceToRoute(b, pointAlong(a, al * i / 16)) > 15 ||
          distanceToRoute(a, pointAlong(b, bl * i / 16)) > 15) {
        return false;
      }
    }
    return true;
  }

  /// Distance from the user to the route (to detect "left the route").
  static double distanceToRoute(List<List<double>> route, List<double> me) {
    double best = double.infinity;
    for (int i = 1; i < route.length; i++) {
      best = math.min(best, _pointToSegment(me, route[i - 1], route[i]));
    }
    if (route.length == 1) best = dist(route.first, me);
    return best;
  }

  /// Project onto segments, not only the closest decoded vertex.
  static RouteProjection? project(List<List<double>> route, List<double> p) {
    RouteProjection? best;
    double along = 0;
    for (int i = 1; i < route.length; i++) {
      final a = route[i - 1], b = route[i];
      final seg = dist(a, b);
      if (seg == 0) continue;
      final f = _fraction(p, a, b);
      final side = _pointToSegment(p, a, b);
      if (best == null || side < best.sideMeters) {
        best = RouteProjection(i - 1, f, along + seg * f, side);
      }
      along += seg;
    }
    return best;
  }

  static List<List<double>> remainingRoute(
    List<List<double>> route,
    List<double> me,
  ) {
    final p = project(route, me);
    if (p == null) return route;
    final a = route[p.segment], b = route[p.segment + 1];
    return [
      [a[0] + (b[0] - a[0]) * p.fraction, a[1] + (b[1] - a[1]) * p.fraction],
      ...route.skip(p.segment + 1),
    ];
  }

  /// Nearest active incident ahead of the user's projected position.
  static RouteHazard? hazardAhead({
    required List<List<double>> route,
    required List<double> me,
    required List<IncidentModel> activeIncidents,
    Set<String> ignoreIds = const {},
  }) {
    final position = project(route, me);
    if (position == null || position.sideMeters > offRouteMeters) return null;
    RouteHazard? best;
    for (final inc in activeIncidents) {
      if (inc.resolved || ignoreIds.contains(inc.id)) continue;
      final p = [inc.latitude, inc.longitude];
      final projected = project(route, p);
      if (projected == null || projected.sideMeters > corridorMeters) continue;
      final ahead = projected.alongMeters - position.alongMeters;
      // Also warn when a hazard is immediately ahead, not just >=30 m away.
      if (ahead < 0) continue;
      if (best == null || ahead < best.metersAhead) {
        best = RouteHazard(inc, ahead, projected.sideMeters);
      }
    }
    return best;
  }

  /// Conservative candidate check: avoid every known active hazard, not
  /// just the incident that triggered the warning.
  static bool avoidsAll(
    List<List<double>> route,
    Iterable<IncidentModel> active,
  ) =>
      route.length >= 2 &&
      !active.any((i) => !i.resolved && passesNear(route, i));

  /// true if [route] passes within [corridorMeters] of [inc].
  static bool passesNear(List<List<double>> route, IncidentModel inc) {
    final p = [inc.latitude, inc.longitude];
    for (int i = 1; i < route.length; i++) {
      if (_pointToSegment(p, route[i - 1], route[i]) <= corridorMeters) {
        return true;
      }
    }
    return false;
  }

  /// Point [t] metres along [route] from its start (for the drive simulator).
  static List<double> pointAlong(List<List<double>> route, double t) {
    double acc = 0;
    for (int i = 1; i < route.length; i++) {
      final seg = dist(route[i - 1], route[i]);
      if (acc + seg >= t) {
        final f = seg == 0 ? 0.0 : (t - acc) / seg;
        return [
          route[i - 1][0] + (route[i][0] - route[i - 1][0]) * f,
          route[i - 1][1] + (route[i][1] - route[i - 1][1]) * f,
        ];
      }
      acc += seg;
    }
    return route.last;
  }

  static double length(List<List<double>> route) {
    double acc = 0;
    for (int i = 1; i < route.length; i++) {
      acc += dist(route[i - 1], route[i]);
    }
    return acc;
  }

  // ---------------- geometry ([lat, lng], metres) ----------------
  static double dist(List<double> a, List<double> b) {
    const r = 6371000.0;
    final dLat = (b[0] - a[0]) * math.pi / 180;
    final dLng = (b[1] - a[1]) * math.pi / 180;
    final h =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a[0] * math.pi / 180) *
            math.cos(b[0] * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.min(1.0, math.sqrt(h)));
  }

  static double _fraction(List<double> p, List<double> a, List<double> b) {
    final cosLat = math.cos(a[0] * math.pi / 180);
    final bx = (b[1] - a[1]) * 111320 * cosLat;
    final by = (b[0] - a[0]) * 110540;
    final px = (p[1] - a[1]) * 111320 * cosLat;
    final py = (p[0] - a[0]) * 110540;
    final len2 = bx * bx + by * by;
    return len2 == 0
        ? 0.0
        : ((px * bx + py * by) / len2).clamp(0.0, 1.0).toDouble();
  }

  /// Distance from point p to segment a-b (local flat projection).
  static double _pointToSegment(
    List<double> p,
    List<double> a,
    List<double> b,
  ) {
    final cosLat = math.cos(a[0] * math.pi / 180);
    double x(List<double> q) => (q[1] - a[1]) * 111320 * cosLat;
    double y(List<double> q) => (q[0] - a[0]) * 110540;
    final bx = x(b), by = y(b), px = x(p), py = y(p);
    final len2 = bx * bx + by * by;
    double t = len2 == 0 ? 0 : (px * bx + py * by) / len2;
    t = t.clamp(0.0, 1.0).toDouble();
    final dx = px - t * bx, dy = py - t * by;
    return math.sqrt(dx * dx + dy * dy);
  }
}
