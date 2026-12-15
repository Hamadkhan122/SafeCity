import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/heatmap_zone_service.dart';
import 'package:safecity/services/safety_score_service.dart';

void main() {
  final now = DateTime(2026, 12, 12, 12);

  IncidentModel report(
    String id, {
    String category = 'Fire',
    double lat = 34.0,
    DateTime? time,
    String status = 'Verified',
    bool resolved = false,
  }) => IncidentModel(
    id: id,
    reportId: id,
    category: category,
    description: 'Test fixture',
    latitude: lat,
    longitude: 73.0,
    address: '',
    gpsAccuracy: 5,
    imageUrl: '',
    status: status,
    createdAt: time ?? now,
    resolved: resolved,
  );

  test('cluster uses the same 700 metre shared score', () {
    final reports = [
      report('a'),
      report('b', category: 'Accident', lat: 34.001),
    ];
    final zones = HeatmapZoneService.build(incidents: reports, now: now);
    expect(zones.visible, hasLength(1));
    expect(zones.visible.single.reports, hasLength(2));
    final z = zones.visible.single;
    expect(
      z.result.score,
      SafetyScoreService.scoreAt(
        lat: z.center.latitude,
        lng: z.center.longitude,
        incidents: reports,
        radiusMeters: 700,
        now: now,
      ).score,
    );
  });

  test(
    'category filter changes displayed reports but not overall zone score',
    () {
      final reports = [report('a'), report('b', category: 'Accident')];
      final filtered = HeatmapZoneService.build(
        incidents: reports,
        now: now,
        category: 'Fire',
      );
      expect(filtered.matchingReports, 1);
      expect(filtered.visible.single.reports, hasLength(1));
      expect(filtered.visible.single.result.categoryCounts, {
        'Fire': 1,
        'Accident': 1,
      });
    },
  );

  test('expired, rejected and future reports cannot create heat zones', () {
    final zones = HeatmapZoneService.build(
      incidents: [
        report('a', time: now.subtract(const Duration(days: 91))),
        report('b', status: 'Suspicious'),
        report('c', time: now.add(const Duration(days: 1))),
      ],
      now: now,
    );
    expect(zones.visible, isEmpty);
    expect(zones.matchingReports, 0);
  });

  test(
    'radius, date, major filter and cleared evidence preserve existing semantics',
    () {
      final reports = [
        report('a', resolved: true),
        report('b', lat: 34.1),
        report('c', time: now.subtract(const Duration(days: 8))),
      ];
      final zones = HeatmapZoneService.build(
        incidents: reports,
        now: now,
        anchor: const LatLng(34, 73),
        radius: 1000,
        days: 7,
      );
      expect(zones.matchingReports, 1);
      expect(zones.visible.single.reports.single.id, 'a');
      expect(
        zones.visible.single.result.score,
        SafetyScoreService.scoreAt(
          lat: 34,
          lng: 73,
          incidents: reports,
          radiusMeters: 700,
          now: now,
        ).score,
      );
      final major = HeatmapZoneService.build(
        incidents: reports,
        now: now,
        majorOnly: true,
      );
      expect(major.visible, isEmpty);
    },
  );
}
