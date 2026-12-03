import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/profile_validation.dart';

void main() {
  test('Name validation rejects whitespace and short names', () {
    expect(ProfileValidation.name('  '), isNotNull);
    expect(ProfileValidation.name('Ab'), isNotNull);
    expect(ProfileValidation.name('  Ali Khan  '), isNull);
  });
  test('Phone validation counts actual digits, not separators', () {
    expect(ProfileValidation.phone('-------'), isNotNull);
    expect(ProfileValidation.phone('123-456'), isNotNull);
    expect(ProfileValidation.phone('0300-1234567'), isNull);
    expect(ProfileValidation.phone('+92 300 1234567'), isNull);
    expect(ProfileValidation.phone('1234567890123456'), isNotNull);
    expect(ProfileValidation.phone('abc1234567'), isNotNull);
  });
  test('Optional and required phone numbers differ', () {
    expect(ProfileValidation.phone(''), isNull);
    expect(ProfileValidation.phone('', required: true), isNotNull);
  });
  test('A new emergency contact may be omitted but cannot be half filled', () {
    expect(ProfileValidation.contactName('', ''), isNull);
    expect(ProfileValidation.contactPhone('', ''), isNull);
    expect(ProfileValidation.contactName('', '03001234567'), isNotNull);
    expect(ProfileValidation.contactPhone('', 'Ali Khan'), isNotNull);
  });
  test('Existing emergency contact cannot be silently removed', () {
    expect(
      ProfileValidation.contactName('', '', existingContact: true),
      isNotNull,
    );
    expect(
      ProfileValidation.contactPhone('', '', existingContact: true),
      isNotNull,
    );
    expect(
      ProfileValidation.contactName(
        'Ali Khan',
        '03001234567',
        existingContact: true,
      ),
      isNull,
    );
  });
  test('Report totals keep partial and rejected statuses distinct', () {
    final stats = ProfileReportStats.fromStatuses([
      'Verified',
      'Partially Verified',
      'Suspicious',
      'Rejected',
      'Pending',
      null,
    ]);
    expect(stats.total, 6);
    expect(stats.verified, 1);
    expect(stats.partial, 1);
    expect(stats.rejected, 2);
    expect(stats.other, 2);
  });
}
