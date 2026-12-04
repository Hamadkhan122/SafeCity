import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/sos_chat_presentation.dart';
import 'package:safecity/services/urgent_text.dart';

void main() {
  test('Coordinates preserve real zero and reject malformed values', () {
    expect(SosChatPresentation.coordinates(0, 0), (0.0, 0.0));
    for (final invalid in [null, '34', double.nan, double.infinity, 91]) {
      expect(SosChatPresentation.coordinates(invalid, 73), isNull);
    }
    expect(SosChatPresentation.coordinates(34, 181), isNull);
  });
  test('Unknown and future timestamps are not described as live', () {
    final now = DateTime.utc(2026, 1, 1);
    expect(
      SosChatPresentation.locationAge(null, now),
      'Update time unavailable',
    );
    expect(
      SosChatPresentation.locationAge(now.add(const Duration(seconds: 1)), now),
      'Update time unavailable',
    );
    expect(
      SosChatPresentation.locationAge(
        now.subtract(const Duration(days: 2)),
        now,
      ),
      'Shared 2 d ago',
    );
  });
  test('Date separators compare calendar days', () {
    final a = DateTime(2026, 1, 1, 23, 59);
    expect(SosChatPresentation.sameDay(a, DateTime(2026, 1, 1)), isTrue);
    expect(SosChatPresentation.sameDay(a, DateTime(2026, 1, 2)), isFalse);
    expect(SosChatPresentation.sameDay(a, null), isFalse);
  });
  test('Only successful unchanged submitted draft is cleared', () {
    expect(
      SosChatPresentation.shouldClearDraft(' hello ', 'hello', ' hello '),
      isTrue,
    );
    expect(
      SosChatPresentation.shouldClearDraft('draft', 'Please call me', 'draft'),
      isFalse,
    );
    expect(
      SosChatPresentation.shouldClearDraft('hello', 'hello', 'new draft'),
      isFalse,
    );
  });
  test('Quick replies support both roles and three languages', () {
    for (var i = 0; i < 3; i++) {
      expect(SosChatPresentation.replies(owner: true, language: i), isNotEmpty);
      expect(
        SosChatPresentation.replies(owner: false, language: i),
        isNotEmpty,
      );
    }
    expect(
      SosChatPresentation.replies(owner: true, language: 0).first,
      'Please call me',
    );
    expect(
      SosChatPresentation.replies(owner: false, language: 0).first,
      'On my way',
    );
  });
  test('Urgency and RTL behavior remain available in three languages', () {
    expect(UrgentText.isUrgent('help me'), isTrue);
    expect(UrgentText.isUrgent('bachao'), isTrue);
    expect(UrgentText.isUrgent('مدد کرو'), isTrue);
    expect(UrgentText.isRtl('مدد کرو'), isTrue);
    expect(UrgentText.isUrgent('hello'), isFalse);
  });
}
