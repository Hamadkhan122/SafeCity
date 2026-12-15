import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('safecity/prefs');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Map<String, Object?> stored;
  late bool fail;
  late bool reject;
  setUp(() async {
    stored = <String, Object?>{};
    fail = false;
    reject = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (fail) throw PlatformException(code: 'storage_failed');
      if (call.method == 'getAll') return stored;
      if (reject) return false;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      stored[args['key'] as String] = args['value'];
      return null;
    });
    await AppSettings.load();
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('Valid stored settings are restored', () async {
    stored.addAll({
      'accidentDetection': true,
      'sensitivity': 2,
      'sosCountdown': 30,
      'incidentAlerts': false,
      'liveLocationSharing': false,
    });
    await AppSettings.load();
    expect(AppSettings.accidentDetection.value, isTrue);
    expect(AppSettings.sensitivity.value, 2);
    expect(AppSettings.sosCountdown.value, 30);
    expect(AppSettings.incidentAlerts.value, isFalse);
    expect(AppSettings.liveLocationSharing.value, isFalse);
  });
  test('Invalid stored numeric settings are normalized', () async {
    stored.addAll({'sensitivity': 99, 'sosCountdown': 0});
    await AppSettings.load();
    expect(AppSettings.sensitivity.value, 2);
    expect(AppSettings.sosCountdown.value, 15);
  });
  test('Successful write updates preference and reload restores it', () async {
    await AppSettings.setIncidentAlerts(false);
    expect(stored['incidentAlerts'], false);
    expect(AppSettings.incidentAlerts.value, isFalse);
    await AppSettings.load();
    expect(AppSettings.incidentAlerts.value, isFalse);
  });
  test('Platform save failure preserves published value', () async {
    fail = true;
    await expectLater(
      AppSettings.setLiveLocationSharing(false),
      throwsA(isA<PlatformException>()),
    );
    expect(AppSettings.liveLocationSharing.value, isTrue);
  });
  test('Native rejection preserves published value', () async {
    reject = true;
    await expectLater(AppSettings.setAccidentDetection(true), throwsStateError);
    expect(AppSettings.accidentDetection.value, isFalse);
  });
  test('Countdown setter persists a supported value', () async {
    await AppSettings.setSosCountdown(-1);
    expect(stored['sosCountdown'], 15);
    expect(AppSettings.sosCountdown.value, 15);
    await AppSettings.setSosCountdown(5);
    expect(stored['sosCountdown'], 5);
  });
  test('Load failure is visible and successful retry clears it', () async {
    fail = true;
    await AppSettings.load();
    expect(AppSettings.loadFailed.value, isTrue);
    fail = false;
    await AppSettings.load();
    expect(AppSettings.loadFailed.value, isFalse);
  });
}
