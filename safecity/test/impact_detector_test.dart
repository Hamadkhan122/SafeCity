import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/impact_detector.dart';

void main() {
  Duration at(int ms) => Duration(milliseconds: ms);

  test('all sensitivity thresholds are used; a single spike never triggers', () {
    for (var sensitivity = 0; sensitivity < 3; sensitivity++) {
      final detector = ImpactDetector();
      final threshold = ImpactDetector.thresholdsG[sensitivity];
      expect(detector.observe(threshold - 0.01, at(0), sensitivity), false);
      expect(detector.observe(threshold - 0.01, at(20), sensitivity), false);
      expect(detector.observe(threshold, at(40), sensitivity), false);
      expect(detector.observe(threshold, at(60), sensitivity), true);
    }
  });

  test('high sensitivity detects smaller sustained impacts than low', () {
    final low = ImpactDetector();
    final high = ImpactDetector();
    expect(low.observe(2.4, at(0), 0), false);
    expect(low.observe(2.4, at(20), 0), false);
    expect(high.observe(2.4, at(0), 2), false);
    expect(high.observe(2.4, at(20), 2), true);
  });

  test('low, invalid or late samples break confirmation', () {
    final detector = ImpactDetector();
    expect(detector.observe(5, at(0), 1), false);
    expect(detector.observe(0, at(20), 1), false);
    expect(detector.observe(5, at(40), 1), false);
    expect(detector.observe(double.nan, at(60), 1), false);
    expect(detector.observe(5, at(80), 1), false);
    expect(detector.observe(double.infinity, at(100), 1), false);
    expect(detector.observe(5, at(120), 1), false);
    expect(detector.observe(5, at(500), 1), false);
    expect(detector.observe(5, at(520), 1), true);
  });

  test('cooldown survives candidate reset and requires confirmation again', () {
    final detector = ImpactDetector();
    expect(detector.observe(5, at(0), 1), false);
    expect(detector.observe(5, at(20), 1), true);
    detector.resetCandidate();
    expect(detector.observe(5, at(1000), 1), false);
    expect(detector.observe(5, at(59999), 1), false);
    expect(detector.observe(5, at(60020), 1), false);
    expect(detector.observe(5, at(60040), 1), true);
  });

  test('changing sensitivity or resetting candidate cannot send stale alert', () {
    final detector = ImpactDetector();
    expect(detector.observe(5, at(0), 0), false);
    expect(detector.observe(5, at(20), 2), false);
    detector.resetCandidate();
    expect(detector.observe(5, at(40), 2), false);
    expect(detector.observe(5, at(60), 2), true);
  });
}
