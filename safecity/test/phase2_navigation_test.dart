// SafeCity UI phase 2 tests
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/widgets/premium_bottom_nav.dart';

void main() {
  testWidgets('five destinations dispatch correct indices', (tester) async {
    var index = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => PremiumBottomNav(
              currentIndex: index,
              onTap: (value) => setState(() => index = value),
            ),
          ),
        ),
      ),
    );
    for (final (i, label) in ['Home', 'Map', 'Report', 'SOS', 'More'].indexed) {
      await tester.tap(find.text(label));
      await tester.pump();
      expect(index, i);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigation fits compact screen at 150 percent text size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          bottomNavigationBar: PremiumBottomNav(currentIndex: 3, onTap: (_) {}),
        ),
      ),
    );
    expect(find.text('SOS'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
