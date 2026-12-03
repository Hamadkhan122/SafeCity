import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/incident_model.dart';
import 'package:safecity/services/safety_score_service.dart';

void main() {
  final now = DateTime(2026, 12, 4, 12);

  IncidentModel report({
    String id = 'r1',
    DateTime? time,
    String category = 'Fire',
    String status = 'Verified',
    bool resolved = false,
  }) => IncidentModel(
    id: id,
    reportId: id,
    category: category,
    description: 'Test fixture only',
    latitude: 34.0,
    longitude: 73.0,
    address: '',
    gpsAccuracy: 10,
    imageUrl: '',
    status: status,
    createdAt: time ?? now,
    resolved: resolved,
  );

  SafetyResult score(List<IncidentModel> reports) => SafetyScoreService.scoreAt(
    lat: 34,
    lng: 73,
    incidents: reports,
    radiusMeters: 700,
    now: now,
  );

  test('Radius label does not round 700 metres to one kilometre', () {
    expect(SafetyScoreService.formatRadius(700), '700 m');
    expect(SafetyScoreService.formatRadius(1000), '1 km');
    expect(SafetyScoreService.formatRadius(1500), '1.5 km');
  });

  test('Same centre and radius produces same shared score', () {
    final reports = [report()];
    expect(score(reports).score, 97);
    expect(score(reports).incidentCount, 1);
    expect(score(reports).categoryCounts, {'Fire': 1});
  });

  test('Future and expired reports contribute no risk', () {
    final result = score([
      report(time: now.add(const Duration(minutes: 10))),
      report(id: 'r2', time: now.subtract(const Duration(days: 91))),
    ]);
    expect(result.score, 100);
    expect(result.incidentCount, 0);
  });

  test('Age factor uses exact day boundary', () {
    expect(
      SafetyScoreService.timeFactor(now.subtract(const Duration(days: 1)), now),
      1.0,
    );
    expect(
      SafetyScoreService.timeFactor(
        now.subtract(const Duration(days: 1, minutes: 1)),
        now,
      ),
      .7,
    );
  });

  test('Cleared history contributes thirty percent of active risk', () {
    expect(score([report(resolved: true)]).totalRisk, closeTo(.9, .0001));
    expect(score([report(resolved: true)]).score, 99);
  });

  test('Rejected reports do not affect area score', () {
    final result = score([
      report(status: 'Suspicious'),
      report(id: 'r2', status: 'Rejected'),
    ]);
    expect(result.score, 100);
    expect(result.incidentCount, 0);
  });

  test('Cleared corroborated incidents do not trigger active detours', () {
    final t = DateTime.now();
    final reports = [
      for (var n = 0; n < 3; n++) report(id: 'r$n', time: t, resolved: true),
    ];
    expect(
      SafetyScoreService.hotspotsBetween(
        oLat: 33.99,
        oLng: 72.99,
        dLat: 34.01,
        dLng: 73.01,
        incidents: reports,
        minRisk: .5,
      ),
      isEmpty,
    );
  });
}
