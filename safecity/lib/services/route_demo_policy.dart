import '../models/incident_model.dart';

/// Pure distance and evidence validation for local-only route simulation.
class RouteDemoPolicy {
  static const maxIncidents = 12;
  static const minDistance = 30.0;

  /// A rehearsal must not mistake a real road-damage report for a local test.
  /// Real navigation must never use a local or legacy test report.
  static List<IncidentModel> routeEvidence(
    Iterable<IncidentModel> incidents, {
    required bool simulating,
    bool allowSamplePreview = false,
  }) => incidents.where((incident) {
    return simulating
        ? incident.isTest && incident.id.startsWith('local-test-')
        : !incident.isTest && (!incident.isDemo || allowSamplePreview);
  }).toList();

  static String hazardLabel(IncidentModel incident, double metersAhead) {
    final distance = metersAhead < 1000
        ? '${metersAhead.round()} m'
        : '${(metersAhead / 1000).toStringAsFixed(1)} km';
    final prefix = incident.isTest ? 'TEST · ' : incident.isDemo ? 'SAMPLE · ' : '';
    return '$prefix${incident.category} reported $distance ahead';
  }

  /// Comma-separated meters, no duplicate, invalid or non-finite values.
  static List<double>? parseDistances(String text) {
    final parts = text.split(',');
    if (parts.length > maxIncidents) return null;
    final result = <double>[];
    for (final part in parts) {
      final distance = double.tryParse(part.trim());
      if (distance == null ||
          !distance.isFinite ||
          distance < minDistance ||
          result.contains(distance)) {
        return null;
      }
      result.add(distance);
    }
    return result;
  }

  /// Absolute along-route offsets. Reject the entire batch rather than clamp
  /// an out-of-range request to the destination or silently drop an incident.
  static List<double>? targets({
    required List<double> distances,
    required double from,
    required double routeLength,
    required int existingCount,
  }) {
    if (!from.isFinite ||
        !routeLength.isFinite ||
        from < 0 ||
        from > routeLength ||
        existingCount < 0 ||
        distances.isEmpty ||
        existingCount + distances.length > maxIncidents ||
        distances.toSet().length != distances.length) {
      return null;
    }
    final result = <double>[];
    for (final distance in distances) {
      if (!distance.isFinite ||
          distance < minDistance ||
          distance > routeLength - from) {
        return null;
      }
      result.add(from + distance);
    }
    return result;
  }
}
