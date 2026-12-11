import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/sos_phone_contact_service.dart';

void main() {
  test('Pakistan local, international and formatted phone normalize equally', () {
    for (final number in ['03001234567', '+92 300 1234567', '923001234567', '00923001234567']) {
      expect(SosPhoneContactService.normalize(number), '+923001234567');
    }
  });
  test('Reject ambiguous and malformed phones instead of matching last digits', () {
    for (final number in ['', '123', '3001234567', 'abc+923001234567', '+000123456789']) {
      expect(SosPhoneContactService.normalize(number), isNull);
    }
    expect(SosPhoneContactService.normalize('+12025550123'), '+12025550123');
  });
}
