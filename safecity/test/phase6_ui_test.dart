import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/models/notification_model.dart';
import 'package:safecity/widgets/notification_tile.dart';
import 'package:safecity/widgets/surface_section.dart';

Widget host(Widget child, Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  home: Scaffold(
    body: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
      child: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(width: 320, child: SingleChildScrollView(child: child)),
      ),
    ),
  ),
);

NotificationModel alert(bool read) => NotificationModel(
  id: 'test-alert',
  title: 'Fire reported',
  message: 'Example alert',
  category: 'Fire',
  latitude: 34,
  longitude: 73,
  createdAt: DateTime(2026, 1, 1),
  isRead: read,
  userId: null,
);

void main() {
  testWidgets('Account section wraps a long email at large text size', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const SurfaceSection(
          title: 'long.account.address.for.testing@example.com',
          description: 'Account status',
          children: [Text('Email verified')],
        ),
        Brightness.light,
      ),
    );
    expect(find.text('Email verified'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Section card follows both themes', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        host(const SurfaceSection(title: 'Account', children: []), brightness),
      );
      await tester.pumpAndSettle();
      final card = tester.widget<Card>(find.byType(Card));
      final context = tester.element(find.byType(SurfaceSection));
      expect(card.color, Theme.of(context).colorScheme.surface);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Unread notification has text and usable mark-read action', (
    tester,
  ) async {
    var marked = false;
    await tester.pumpWidget(
      host(
        NotificationTile(
          notification: alert(false),
          distanceMeters: 500,
          onTap: () {},
          onMarkRead: () => marked = true,
        ),
        Brightness.dark,
      ),
    );
    expect(find.text('Fire · Unread'), findsOneWidget);
    await tester.tap(find.byTooltip('Mark as read'));
    expect(marked, isTrue);
    expect(tester.takeException(), isNull);
  });
}
