import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/aive_service.dart';
import 'package:safecity/services/tflite_image_classifier.dart';

void main() {
  test('weak road-damage evidence is not inflated by screen class', () {
    final score = TfliteImageClassifier.incidentCategoryScore('Road Damage', {
      'road_damage': 0.46,
      'screen': 0.19,
      'normal': 0.35,
    });
    expect(score, 0.46);
    final verdict = AiveService.photoVerdict(
      'Road Damage',
      ImageAnalysis(categoryScore: score),
    );
    expect(verdict.passed, isFalse);
  });

  test('strong incident evidence preserves the original category score', () {
    for (final entry in {
      'Accident': 'accident',
      'Fire': 'fire',
      'Road Damage': 'road_damage',
    }.entries) {
      final score = TfliteImageClassifier.incidentCategoryScore(entry.key, {
        entry.value: 0.80,
        'screen': 0.10,
        'normal': 0.10,
      });
      expect(score, 0.80);
      expect(
        AiveService.photoVerdict(
          entry.key,
          ImageAnalysis(categoryScore: score),
        ).passed,
        isTrue,
      );
    }
  });

  test('missing category output is not fabricated', () {
    final score = TfliteImageClassifier.incidentCategoryScore('Road Damage', {
      'normal': 1.0,
    });
    expect(score, isNull);
    expect(
      AiveService.photoVerdict(
        'Road Damage',
        ImageAnalysis(categoryScore: score),
      ).passed,
      isFalse,
    );
  });
}
