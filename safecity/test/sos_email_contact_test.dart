import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/sos_email_contact_service.dart';

void main() {
  test('normalizes exact email without guessing account identity', () {
    expect(
      SosEmailContactService.normalize(' Contact@Example.com '),
      'contact@example.com',
    );
    expect(
      SosEmailContactService.normalize('a+b@example.com'),
      'a+b@example.com',
    );
  });
  test('rejects empty, ambiguous and malformed contact addresses', () {
    for (final s in [
      '',
      '03001234567',
      'a@b',
      'a b@example.com',
      'a/b@example.com',
      'a@@example.com',
    ]) {
      expect(SosEmailContactService.normalize(s), isNull);
    }
  });
}
