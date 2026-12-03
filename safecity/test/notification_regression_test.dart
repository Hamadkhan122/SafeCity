import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:safecity/models/notification_model.dart';
import 'package:safecity/services/notification_service.dart';

NotificationModel sample(String id, {String? uid, bool read = false}) =>
    NotificationModel(
      id: id,
      title: 'Fire reported',
      message: 'Example',
      category: 'Fire',
      latitude: 34,
      longitude: 73,
      createdAt: DateTime(2026, 1, 1),
      isRead: read,
      userId: uid,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('Missing or malformed coordinates cannot open map at zero', () {
    expect(NotificationModel.fromMap('a', {}).hasLocation, isFalse);
    expect(
      NotificationModel.fromMap('a', {
        'latitude': 'bad',
        'longitude': 73,
      }).hasLocation,
      isFalse,
    );
    expect(NotificationModel.validCoordinates(91, 73), isFalse);
    expect(NotificationModel.validCoordinates(0, 0), isTrue);
  });
  test('Read state ignores old shared isRead and is per account', () {
    final rows = [sample('a', read: true), sample('b')];
    expect(
      NotificationService.forAccount(rows, 'one', {'b'}).map((n) => n.isRead),
      [false, true],
    );
    expect(
      NotificationService.forAccount(rows, 'two', {}).map((n) => n.isRead),
      [false, false],
    );
  });
  test('Own reports and duplicate document IDs are excluded', () {
    final rows = [
      sample('a', uid: 'me'),
      sample('b', uid: 'other'),
      sample('b'),
    ];
    expect(NotificationService.forAccount(rows, 'me', {}).map((n) => n.id), [
      'b',
    ]);
  });
  test('Unread count matches filtered feed', () {
    final f = NotificationFeed(
      NotificationService.forAccount([sample('a'), sample('b')], 'me', {'a'}),
      fromCache: false,
    );
    expect(f.unread, 1);
  });
  test(
    'Concurrent receipt writes preserve both ids and account isolation',
    () async {
      final a = NotificationReadStore();
      final b = NotificationReadStore();
      await Future.wait([
        a.mark('one', ['x']),
        b.mark('one', ['y']),
        b.mark('two', ['z']),
      ]);
      expect(await a.read('one'), {'x', 'y'});
      expect(await b.read('two'), {'z'});
    },
  );
  test('Stable report key preserves legacy schema', () {
    expect(NotificationModel.fromMap('report_abc', {}).reportDocId, 'abc');
    expect(NotificationModel.fromMap('legacy', {}).reportDocId, isNull);
  });
  test('Missing and future timestamps are not shown as just now', () {
    expect(NotificationModel.fromMap('a', {}).timeLabel(), 'Time unavailable');
    expect(
      sample('a').timeLabel(now: DateTime(2025, 12, 31)),
      'Time unconfirmed',
    );
  });
}
