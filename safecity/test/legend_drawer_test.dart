import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/theme/app_theme.dart';
import 'package:safecity/widgets/legend_drawer.dart';

Future<GlobalKey<ScaffoldState>> openLegend(
  WidgetTester tester,
  LegendDrawer legend,
) async {
  final key = GlobalKey<ScaffoldState>();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        key: key,
        endDrawer: legend,
        body: const SizedBox.expand(),
      ),
    ),
  );
  key.currentState!.openEndDrawer();
  await tester.pumpAndSettle();
  return key;
}

void main() {
  testWidgets('Legend retains category labels, count and selection callback', (
    tester,
  ) async {
    String? chosen;
    await openLegend(
      tester,
      LegendDrawer(
        selected: 'Police Station',
        counts: const {'Police Station': 17},
        onSelect: (value) => chosen = value,
      ),
    );
    expect(find.text('17'), findsOneWidget);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    await tester.tap(find.text('Police Station'));
    expect(chosen, 'Police Station');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Unavailable data does not present a zero count as confirmed', (
    tester,
  ) async {
    await openLegend(
      tester,
      const LegendDrawer(
        counts: {'Police Station': 0, 'Accident': 0},
        placesReady: false,
        reportsReady: false,
      ),
    );
    expect(find.text('0'), findsNothing);
    expect(find.text('—'), findsWidgets);
    expect(
      find.text('Place data may be incomplete or unavailable.'),
      findsOneWidget,
    );
    expect(
      find.text('Report data may be cached or unavailable.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'Dark legend scrolls to route key on a narrow screen and closes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final key = await openLegend(tester, const LegendDrawer(darkMode: true));
      final drawer = tester.widget<Drawer>(find.byType(Drawer));
      expect(drawer.backgroundColor, AppTheme.dark.scaffoldBackgroundColor);
      await tester.ensureVisible(find.text('Blue route'));
      await tester.pumpAndSettle();
      expect(
        find.text('Selected; report or clearance data unavailable'),
        findsOneWidget,
      );
      expect(find.text('Safe · 70–100'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Close legend'));
      await tester.pumpAndSettle();
      expect(key.currentState!.isEndDrawerOpen, isFalse);
    },
  );
}
