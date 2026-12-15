import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/aive_service.dart';
import 'package:safecity/services/report_strike_service.dart';
import 'package:safecity/services/tflite_image_classifier.dart';

void main() {
  test('Strong texture blocks screen recapture', () {
    final result = TfliteImageClassifier.screenDecision(
      modelScreen: 0.0,
      texture: 0.95,
    );

    final verdict = AiveService.photoVerdict(
      'Fire',
      ImageAnalysis(
        categoryScore: 1.0,
        screenProbability: result.score,
        screenEvidence: result.evidence,
      ),
    );

    expect(verdict.passed, isFalse);
    expect(verdict.score, 0);
    expect(verdict.isScreen, isTrue);
    expect(ReportStrikeService.strikeFromFlags(verdict.flags), isNull);
    expect(result.evidence, 'screen pixel pattern');
  });

  test('Texture threshold boundary', () {
    expect(
      TfliteImageClassifier.screenDecision(
        modelScreen: 0,
        texture: 0.849,
      ).score,
      lessThan(AiveService.screenRejectMin),
    );

    expect(
      TfliteImageClassifier.screenDecision(modelScreen: 0, texture: 0.85).score,
      greaterThanOrEqualTo(AiveService.screenRejectMin),
    );
  });

  test('Strong screen evidence retains strike behavior', () {
    final result = TfliteImageClassifier.screenDecision(
      modelScreen: 0.95,
      texture: 0,
    );

    final verdict = AiveService.photoVerdict(
      'Fire',
      ImageAnalysis(categoryScore: 1, screenProbability: result.score),
    );

    expect(
      ReportStrikeService.strikeFromFlags(verdict.flags),
      StrikeReason.screen,
    );
  });

  test('Device evidence requires supporting screen score', () {
    expect(
      TfliteImageClassifier.screenDecision(
        modelScreen: 0.31,
        texture: 0,
        device: 'laptop',
      ).score,
      0.55,
    );

    expect(
      TfliteImageClassifier.screenDecision(
        modelScreen: 0.10,
        texture: 0,
        device: 'laptop',
      ).score,
      lessThan(AiveService.screenRejectMin),
    );
  });
}
