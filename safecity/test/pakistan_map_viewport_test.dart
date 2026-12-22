import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/widgets/pakistan_map_backdrop.dart';

void main() {
  testWidgets('Shared viewport keeps moving while its page scrolls', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            PakistanMapBackdrop(fullPage: true, child: child!),
        home: Scaffold(
          backgroundColor: Colors.transparent,
          body: PakistanMapBackdrop(
            child: ListView.builder(
              itemCount: 50,
              itemBuilder: (context, index) =>
                  ListTile(title: Text('Row $index')),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    final motion = find.byKey(const ValueKey('pakistan-map-viewport-motion'));
    expect(motion, findsOneWidget);
    final before = tester
        .widget<Transform>(motion)
        .transform
        .getTranslation()
        .y;
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pump(const Duration(seconds: 3));
    final after = tester.widget<Transform>(motion).transform.getTranslation().y;
    expect(after, isNot(before));
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Viewport switches tint with light, dark and system themes', (
    tester,
  ) async {
    Widget app(ThemeMode mode) => MaterialApp(
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      themeMode: mode,
      themeAnimationDuration: Duration.zero,
      builder: (context, child) =>
          PakistanMapBackdrop(fullPage: true, child: child!),
      home: const Scaffold(
        backgroundColor: Colors.transparent,
        body: Text('Page'),
      ),
    );
    final map = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image is AssetImage &&
          (widget.image as AssetImage).assetName == 'assets/pakistan_map.png',
    );
    await tester.pumpWidget(app(ThemeMode.light));
    await tester.pump();
    expect(tester.widget<Image>(map).color, const Color(0xFF3975B6));
    await tester.pumpWidget(app(ThemeMode.dark));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Image>(map).color, const Color(0xFF80BFFF));
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.light;
    addTearDown(
      tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
    );
    await tester.pumpWidget(app(ThemeMode.system));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Image>(map).color, const Color(0xFF3975B6));
    tester.binding.platformDispatcher.platformBrightnessTestValue =
        Brightness.dark;
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Image>(map).color, const Color(0xFF80BFFF));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
