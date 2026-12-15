import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/connect_service.dart';

void main() {
  const a = 'abcdefghijklmnopqrstuvwx1234';
  const b = 'zyxwvutsrqponmlkjihgfedc4321';
  test('SafeCity IDs are exact, high entropy account identifiers', () {
    expect(ConnectService.parseId(' SC-$a '), a);
    expect(ConnectService.parseId('SC-123456'), isNull);
    expect(ConnectService.parseId('https://example.org/SC-$a'), isNull);
    expect(ConnectService.parseId('SC-$a/other'), isNull);
  });
  test('Both users derive the same private conversation ID', () {
    expect(ConnectService.chatId(a, b), ConnectService.chatId(b, a));
    expect(ConnectService.chatId(a, b), '$a~$b');
  });
  test(
    'Manual Pakistan phone number normalizes for external communication',
    () {
      expect(ConnectService.phone('0300 1234567'), '+923001234567');
      expect(ConnectService.phone('+92 (300) 1234567'), '+923001234567');
      expect(ConnectService.phone('abc123'), isNull);
    },
  );
}
