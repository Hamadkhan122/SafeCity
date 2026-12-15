import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/screens/splash_screen.dart';
import 'package:safecity/widgets/brand_logo.dart';

void main() {
  testWidgets('Splash screen smoke test', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SplashScreen()));
    expect(find.text('SafeCity'), findsOneWidget);
    expect(find.text('Protect • Report • Respond'), findsOneWidget);
    expect(find.byType(BrandLogo), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
