import 'package:flutter_test/flutter_test.dart';
import 'package:safecity/services/sos_policy.dart';
import 'package:safecity/services/settings_service.dart';

void main() {
  test('valid GPS bounds including equator', () {
    expect(SosPolicy.validCoordinates(0, 0), isTrue);
    expect(SosPolicy.validCoordinates(90, -180), isTrue);
  });
  test('invalid coordinates rejected', () {
    for (final value in [null, '34', double.nan, double.infinity, 91]) {
      expect(SosPolicy.validCoordinates(value, 73), isFalse);
    }
    expect(SosPolicy.validCoordinates(34, 181), isFalse);
  });
  test('fresh fixes exclude stale and future times', () {
    final now = DateTime.utc(2026, 1, 1);
    expect(SosPolicy.freshFix(now, now), isTrue);
    expect(
      SosPolicy.freshFix(now.subtract(const Duration(minutes: 3)), now),
      isFalse,
    );
    expect(
      SosPolicy.freshFix(now.add(const Duration(minutes: 1)), now),
      isFalse,
    );
  });
  test('tracking requires all safety conditions', () {
    for (var mask = 0; mask < 32; mask++) {
      expect(
        SosPolicy.mayTrack(
          sharing: (mask & 1) != 0,
          authenticated: (mask & 2) != 0,
          active: (mask & 4) != 0,
          owner: (mask & 8) != 0,
          serverConfirmed: (mask & 16) != 0,
        ),
        mask == 31,
      );
    }
  });
  test('sharing fails closed when preferences failed to load', () {
    final previous = AppSettings.loadFailed.value;
    final sharing = AppSettings.liveLocationSharing.value;
    addTearDown(() {
      AppSettings.loadFailed.value = previous;
      AppSettings.liveLocationSharing.value = sharing;
    });
    AppSettings.liveLocationSharing.value = true;
    AppSettings.loadFailed.value = true;
    expect(SosPolicy.sharingAllowed, isFalse);
    AppSettings.loadFailed.value = false;
    expect(SosPolicy.sharingAllowed, isTrue);
    AppSettings.liveLocationSharing.value = false;
    expect(SosPolicy.sharingAllowed, isFalse);
  });
  test('native SMS acknowledgement is not delivery proof', () {
    expect(
      SosPolicy.smsStatus(accepted: true, composerOpened: false),
      contains('not confirmed'),
    );
  });
  test('composer requires explicit send', () {
    expect(
      SosPolicy.smsStatus(accepted: false, composerOpened: true),
      contains('Tap Send'),
    );
    expect(
      SosPolicy.smsStatus(accepted: false, composerOpened: false),
      contains('not confirmed'),
    );
  });
}
