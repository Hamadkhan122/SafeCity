import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/sample_incident_data.dart';

void main() {
  test('production and synthetic report feeds remain disjoint', () {
    final records = <Map<String, dynamic>>[
      {'category': 'Fire'},
      {'isDemo': false, 'category': 'Accident'},
      {'isDemo': true, 'demoBatchId': SampleIncidentData.batch},
      {'isDemo': true, 'demoBatchId': 'old-batch'},
      {'isDemo': true},
    ];
    expect(records.where((r) => SampleIncidentData.belongsTo(r, sample: false)).length, 2);
    expect(records.where((r) => SampleIncidentData.belongsTo(r, sample: true)).length, 1);
    for (final r in records) {
      expect(
        SampleIncidentData.belongsTo(r, sample: true) &&
            SampleIncidentData.belongsTo(r, sample: false),
        false,
      );
    }
  });

  test('sample reader never selects a production or sensitive collection', () {
    expect(SampleIncidentData.path('reports'), 'fyp_evaluation/fyp2026/reports');
    expect(SampleIncidentData.path('incident_updates'), 'fyp_evaluation/fyp2026/incident_updates');
    for (final name in ['users', 'notifications', 'sos_alerts_v2', '../reports', 'connect_chats']) {
      expect(() => SampleIncidentData.path(name), throwsArgumentError);
    }
  });
}
