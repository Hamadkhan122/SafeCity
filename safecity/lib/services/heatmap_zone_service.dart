import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../models/incident_model.dart';
import 'safety_score_service.dart';

class HeatmapZone {
  final String id;
  final String name;
  final LatLng center;
  final SafetyResult result;
  final List<IncidentModel> reports;
  const HeatmapZone(this.id, this.name, this.center, this.result, this.reports);
}

class HeatmapZones {
  final List<HeatmapZone> visible;
  final int totalZones;
  final int matchingReports;
  const HeatmapZones(this.visible, this.totalZones, this.matchingReports);
}

/// Same 500 m clustering and 700 m scoring used by the original heatmap.
/// Filters affect displayed clusters, not the overall zone score.
class HeatmapZoneService {
  static const zoneRadius = 700.0;
  static const clusterMeters = 500.0;
  static const maxZones = 15;

  static double _distance(LatLng a, LatLng b) =>
      SafetyScoreService.distanceMeters(
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      );

  static LatLng _point(IncidentModel i) => LatLng(i.latitude, i.longitude);

  static HeatmapZones build({
    required List<IncidentModel> incidents,
    required DateTime now,
    String category = 'All',
    int days = 90,
    LatLng? anchor,
    double? radius,
    bool majorOnly = false,
  }) {
    final source = incidents
        .where(
          (i) =>
              !i.isTest &&
              SafetyScoreService.isSupportedCategory(i.category) &&
              SafetyScoreService.isPublicStatus(i.status) &&
              SafetyScoreService.timeFactor(i.createdAt, now) > 0 &&
              i.latitude.isFinite &&
              i.longitude.isFinite &&
              i.latitude.abs() <= 90 &&
              i.longitude.abs() <= 180,
        )
        .toList();
    final cutoff = now.subtract(Duration(days: days));
    final reports = source
        .where(
          (i) =>
              (category == 'All' || i.category == category) &&
              (i.createdAt == null || !i.createdAt!.isBefore(cutoff)) &&
              (anchor == null ||
                  radius == null ||
                  _distance(anchor, _point(i)) <= radius),
        )
        .toList();
    final risks = {
      for (final i in reports)
        i.id: SafetyScoreService.incidentRisk(
          i.category,
          i.createdAt,
          i.resolved
              ? SafetyScoreService.clearedWeight
              : SafetyScoreService.trustFor(i.status),
          now,
        ),
    };
    reports.sort((a, b) {
      final byRisk = risks[b.id]!.compareTo(risks[a.id]!);
      return byRisk != 0 ? byRisk : a.id.compareTo(b.id);
    });
    final assigned = <String>{};
    final zones = <HeatmapZone>[];
    for (final seed in reports) {
      if (assigned.contains(seed.id)) continue;
      final center = _point(seed);
      final members = <IncidentModel>[];
      for (final i in reports) {
        if (assigned.contains(i.id) ||
            _distance(center, _point(i)) > clusterMeters) {
          continue;
        }
        assigned.add(i.id);
        members.add(i);
      }
      final result = SafetyScoreService.scoreAt(
        lat: center.latitude,
        lng: center.longitude,
        incidents: source,
        radiusMeters: zoneRadius,
        now: now,
      );
      if (majorOnly && result.score >= 85) continue;
      final name = seed.address.trim().isEmpty
          ? 'Area ${center.latitude.toStringAsFixed(3)}, ${center.longitude.toStringAsFixed(3)}'
          : seed.address;
      zones.add(
        HeatmapZone(seed.id, name, center, result, List.unmodifiable(members)),
      );
    }
    zones.sort((a, b) {
      final byScore = a.result.score.compareTo(b.result.score);
      return byScore != 0 ? byScore : a.id.compareTo(b.id);
    });
    return HeatmapZones(
      List.unmodifiable(zones.take(maxZones)),
      zones.length,
      reports.length,
    );
  }
}
