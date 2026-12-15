import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/safety_score_service.dart';
import 'package:safecity/widgets/safety_score_card.dart';

Widget host(Brightness brightness, double scale, {VoidCallback? onTap}) =>
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(
        body: Center(
          child: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: 280,
              child: SafetyScoreCard(
                title: 'Area Safety',
                score: 98,
                level: SafetyLevel.safe,
                subtitle: '9 incident(s) within 1 km',
                onTap: onTap,
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('map safety card has readable light and dark risk colors', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(host(brightness, 1));
      await tester.pumpAndSettle();
      final label = tester.widget<Text>(
        find.text('Area Safety · Low reported risk'),
      );
      expect(
        label.style?.color,
        brightness == Brightness.dark
            ? const Color(0xff86EFAC)
            : const Color(0xff166534),
      );
      expect(find.text('98/100'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('map safety card fits narrow layout at 150 percent text size', (
    tester,
  ) async {
    await tester.pumpWidget(host(Brightness.dark, 1.5));
    expect(find.text('9 incident(s) within 1 km'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('map safety card retains details action', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      host(Brightness.light, 1, onTap: () => tapped = true),
    );
    await tester.tap(find.text('Area Safety · Low reported risk'));
    expect(tapped, isTrue);
  });
}
