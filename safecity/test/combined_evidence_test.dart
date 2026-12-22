import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/incident_status_service.dart';
import 'package:safecity/services/heatmap_zone_service.dart';
import 'package:safecity/services/route_demo_policy.dart';
import 'package:safecity/services/safety_score_service.dart';
import 'package:safecity/services/sample_incident_data.dart';

void main() {
  final now = DateTime(2026, 12, 22, 12);
  IncidentModel report(bool sample, {bool testOnly = false}) => IncidentModel(
    id: SampleIncidentData.previewId('same-id', sample: sample),
    reportId: 'same-id',
    category: 'Fire',
    description: '',
    latitude: SampleIncidentData.latitude,
    longitude: SampleIncidentData.longitude,
    address: '',
    gpsAccuracy: 5,
    imageUrl: '',
    status: 'Verified',
    createdAt: now.subtract(const Duration(minutes: 15)),
    userId: 'owner',
    isDemo: sample,
    isTest: testOnly,
  );

  test('scoped report and vote ids cannot collide across namespaces', () {
    final real = report(false);
    final demo = report(true);
    expect(real.id, isNot(demo.id));
    final resolved = IncidentStatusService.applyStatus(
      [real, demo],
      {demo.id: const IncidentVotes(clearedBy: {'owner'})},
    );
    // Time expiry is evaluated against the current clock, so test the
    // namespace-specific vote with an explicit fixture time instead.
    final votes = {demo.id: const IncidentVotes(clearedBy: {'owner'})};
    expect(IncidentStatusService.isActive(real, votes[real.id], now), isTrue);
    expect(IncidentStatusService.isActive(demo, votes[demo.id], now), isFalse);
    expect(resolved.last.isDemo, isTrue);
    expect(demo.withResolved(true).isDemo, isTrue);
  });

  test('live readers reject synthetic or ambiguous demo-tagged data', () {
    expect(SampleIncidentData.belongsTo({'isDemo': true}, sample: false), isFalse);
    expect(SampleIncidentData.belongsTo({'isDemo': 'true'}, sample: false), isFalse);
    expect(SampleIncidentData.belongsTo({'demoBatchId': SampleIncidentData.batch}, sample: false), isFalse);
    expect(SampleIncidentData.belongsTo({'isDemo': false}, sample: false), isTrue);
    expect(SampleIncidentData.belongsTo({'isDemo': true, 'demoBatchId': SampleIncidentData.batch},
        sample: true), isTrue);
  });

  test('area score includes both sources without merging their corroboration', () {
    final real = report(false);
    final sample = report(true);
    SafetyResult score(List<IncidentModel> evidence) => SafetyScoreService.scoreAt(
      lat: SampleIncidentData.latitude,
      lng: SampleIncidentData.longitude,
      incidents: evidence,
      now: now,
    );
    final live = score([real]);
    final fixture = score([sample]);
    final combined = score([real, sample]);
    expect(combined.incidentCount, 2);
    expect(combined.score, lessThan(live.score));
    expect(combined.score, lessThan(fixture.score));
    expect(combined.totalRisk, closeTo(live.totalRisk + fixture.totalRisk, 0.001));
  });

  test('route score and active hazard count include both in preview', () {
    final real = report(false);
    final sample = report(true);
    final route = [
      [SampleIncidentData.latitude - 0.0004, SampleIncidentData.longitude],
      [SampleIncidentData.latitude + 0.0004, SampleIncidentData.longitude],
    ];
    final combined = RouteDemoPolicy.routeEvidence(
      [real, sample], simulating: false, allowSamplePreview: true);
    final live = RouteDemoPolicy.routeEvidence([real, sample], simulating: false);
    RouteSafetyResult score(List<IncidentModel> records) => SafetyScoreService.scoreRoute(
      points: route, incidents: records, activeHazards: records, now: now);
    expect(combined, [real, sample]);
    expect(live, [real]);
    expect(score(combined).score, lessThan(score(live).score));
    expect(score(combined).activeHazardCount, 2);
    expect(score(live).activeHazardCount, 1);
  });

  test('heatmap uses both sources and the same combined risk algorithm', () {
    final real = report(false);
    final sample = report(true);
    final zones = HeatmapZoneService.build(incidents: [real, sample], now: now);
    final singleSource = HeatmapZoneService.build(incidents: [real], now: now);
    expect(zones.matchingReports, 2);
    final zone = zones.visible.single;
    expect(zone.reports.map((i) => i.isDemo).toSet(), {false, true});
    expect(zone.result.incidentCount, 2);
    expect(zone.result.score, lessThan(singleSource.visible.single.result.score));
  });

  test('cloud sample and legacy test evidence cannot enter real navigation', () {
    final real = report(false);
    final sample = report(true);
    final testOnly = report(false, testOnly: true);
    expect(RouteDemoPolicy.routeEvidence([real, sample, testOnly], simulating: false), [real]);
    expect(RouteDemoPolicy.routeEvidence([real, sample, testOnly], simulating: false,
        allowSamplePreview: true), [real, sample]);
    expect(RouteDemoPolicy.hazardLabel(sample, 400), 'SAMPLE · Fire reported 400 m ahead');
  });
}
