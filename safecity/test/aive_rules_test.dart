import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/aive_service.dart';
import 'package:safecity/services/report_strike_service.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3, 12);
  Map<String, dynamic> report(
    String user, {
    String status = AiveStatus.verified,
    String category = 'Accident',
    double latitude = 34.2,
    Duration age = const Duration(minutes: 10),
    bool testReport = false,
  }) => {
    'userId': user,
    'reportId': 'RP-$user',
    'status': status,
    'category': category,
    'latitude': latitude,
    'longitude': 73.2,
    'createdAt': Timestamp.fromDate(now.subtract(age)),
    'isTest': testReport,
  };
  ({String? duplicateOf, int userLastHour, int corroborating, int nearbyPoints})
  history(List<Map<String, dynamic>> reports) => AiveService.evaluateHistory(
    reports: reports,
    now: now,
    userId: 'me',
    category: 'Accident',
    latitude: 34.2,
    longitude: 73.2,
  );

  test('only distinct verified nearby users contribute points', () {
    expect(history([]).nearbyPoints, 5);
    expect(history([report('a'), report('a')]).nearbyPoints, 8);
    expect(history([report('a'), report('b')]).nearbyPoints, 10);
    expect(
      history([
        report('a', status: 'Pending'),
        report('b', status: AiveStatus.suspicious),
      ]).nearbyPoints,
      5,
    );
  });
  test('rejected own attempt is not a duplicate but counts towards rate', () {
    final result = history([report('me', status: AiveStatus.suspicious)]);
    expect(result.duplicateOf, isNull);
    expect(result.userLastHour, 1);
    expect(history([report('me')]).duplicateOf, 'RP-me');
  });
  test(
    'ignore distant, old, future, other category and route test reports',
    () {
      final result = history([
        report('a', latitude: 35),
        report('b', age: const Duration(hours: 4)),
        report('c', age: const Duration(minutes: -5)),
        report('d', category: 'Fire'),
        report('e', testReport: true),
      ]);
      expect(result.corroborating, 0);
      expect(result.nearbyPoints, 5);
    },
  );
  test('rate count includes own saved attempts with invalid coordinates', () {
    final invalid = report('me')..['latitude'] = 'invalid';
    expect(history([invalid]).userLastHour, 1);
    expect(history([invalid]).duplicateOf, isNull);
    expect(history([for (int i = 0; i < 5; i++) report('me')]).userLastHour, 5);
  });
  test('time bands and future timestamps', () {
    expect(
      AiveService.freshnessPoints(
        now,
        now.subtract(const Duration(minutes: 5)),
        5,
        15,
      ),
      5,
    );
    expect(
      AiveService.freshnessPoints(
        now,
        now.subtract(const Duration(minutes: 15)),
        5,
        15,
      ),
      3,
    );
    expect(
      AiveService.freshnessPoints(
        now,
        now.subtract(const Duration(minutes: 16)),
        5,
        15,
      ),
      1,
    );
    expect(
      AiveService.freshnessPoints(
        now,
        now.add(const Duration(minutes: 1)),
        5,
        15,
      ),
      0,
    );
    expect(AiveService.freshnessPoints(now, null, 5, 15), 0);
  });
  test('strong screen evidence gets strike but uncertain screen does not', () {
    final weak = AiveService.photoVerdict(
      'Accident',
      const ImageAnalysis(
        categoryScore: 0.9,
        screenProbability: 0.55,
        screenEvidence: 'laptop',
      ),
    );
    final strong = AiveService.photoVerdict(
      'Accident',
      const ImageAnalysis(
        categoryScore: 0.9,
        screenProbability: 0.65,
        screenEvidence: 'laptop',
      ),
    );
    expect(weak.passed, isFalse);
    expect(strong.passed, isFalse);
    expect(ReportStrikeService.strikeFromFlags(weak.flags), isNull);
    expect(
      ReportStrikeService.strikeFromFlags(strong.flags),
      StrikeReason.screen,
    );
  });
  test('unavailable and non-finite model output cannot pass photo check', () {
    expect(AiveService.photoVerdict('Fire', null).passed, isFalse);
    expect(
      AiveService.photoVerdict(
        'Fire',
        const ImageAnalysis(categoryScore: double.nan),
      ).passed,
      isFalse,
    );
    expect(
      AiveService.photoVerdict(
        'Fire',
        const ImageAnalysis(categoryScore: 0.9, screenProbability: double.nan),
      ).passed,
      isFalse,
    );
  });
  test('existing category pass boundary is unchanged', () {
    expect(
      AiveService.photoVerdict(
        'Accident',
        const ImageAnalysis(categoryScore: 0.49),
      ).passed,
      isFalse,
    );
    expect(
      AiveService.photoVerdict(
        'Accident',
        const ImageAnalysis(categoryScore: 0.50),
      ).passed,
      isTrue,
    );
  });
}
