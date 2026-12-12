import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safecity/theme/app_appearance.dart';
import 'package:safecity/widgets/appearance_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppAppearance.load();
  });

  test('invalid persisted values fall back to defaults', () {
    final value = AppearancePreferences.decode('invalid:900');
    expect(value.mode, ThemeMode.system);
    expect(value.percent, 100);
  });

  test(
    'appearance saves and reloads independently of safety settings',
    () async {
      await AppAppearance.update(mode: ThemeMode.dark, percent: 130);
      await AppAppearance.load();
      expect(AppAppearance.preferences.value.mode, ThemeMode.dark);
      expect(AppAppearance.preferences.value.percent, 130);
      final store = await SharedPreferences.getInstance();
      expect(store.getKeys(), {AppAppearance.storageKey});
    },
  );

  test('app scaling multiplies rather than replaces device scaling', () {
    const scaler = AppearanceTextScaler(TextScaler.linear(1.25), 1.2);
    expect(scaler.scale(16), closeTo(24, .001));
    expect(scaler.scale(24), closeTo(36, .001));
  });

  testWidgets('theme changes propagate to an existing route and persist', (
    tester,
  ) async {
    await tester.pumpWidget(
      ValueListenableBuilder<AppearancePreferences>(
        valueListenable: AppAppearance.preferences,
        builder: (context, value, _) => MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: value.mode,
          themeAnimationDuration: Duration.zero,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  Text(Theme.of(context).brightness.name),
                  TextButton(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(
                            title: const Text('Appearance Settings'),
                          ),
                          body: const SingleChildScrollView(
                            child: AppearanceSettings(),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Appearance'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(AppAppearance.preferences.value.mode, ThemeMode.dark);
    Navigator.of(tester.element(find.byType(AppearanceSettings))).pop();
    await tester.pumpAndSettle();
    expect(find.text('dark'), findsOneWidget);
  });
}
