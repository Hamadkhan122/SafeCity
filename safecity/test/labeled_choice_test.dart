import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/widgets/labeled_choice.dart';

void main() {
  const options = {'': 'Not specified', 'Medical': 'Medical', 'Fire': 'Fire'};
  Widget host(
    String value,
    ValueChanged<String>? changed, {
    double scale = 1,
  }) => MaterialApp(
    themeAnimationDuration: Duration.zero,
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: 280,
              child: LabeledChoice(
                label: 'Emergency type',
                value: value,
                options: options,
                onChanged: changed,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  testWidgets('choice selects and external reset is reflected', (tester) async {
    String? picked;
    await tester.pumpWidget(host('', (v) => picked = v));
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Medical').last);
    await tester.pumpAndSettle();
    expect(picked, 'Medical');
    await tester.pumpWidget(host('Medical', (v) => picked = v));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      'Medical',
    );
    await tester.pumpWidget(host('', (v) => picked = v));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '',
    );
  });
  testWidgets('busy selector remains disabled', (tester) async {
    await tester.pumpWidget(host('Fire', null));
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .onChanged,
      isNull,
    );
  });
  testWidgets('selector fits 150 percent text on narrow width', (tester) async {
    await tester.pumpWidget(host('Medical', (_) {}, scale: 1.5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  // Phase 45 polish: optional selector label retains selection and semantics.
  testWidgets('hidden selector label remains accessible', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LabeledChoice(
              label: 'Incident category',
              showLabel: false,
              value: 'Medical',
              options: options,
              onChanged: (_) {},
            ),
          ),
        ),
      );
      expect(find.text('Incident category'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Incident category')), findsWidgets);
      expect(
        tester
            .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
            .value,
        'Medical',
      );
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}
