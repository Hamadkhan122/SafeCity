import 'settings_service.dart';

class SosPolicy {
  SosPolicy._();
  static bool get sharingAllowed =>
      !AppSettings.loadFailed.value && AppSettings.liveLocationSharing.value;
  static bool validCoordinates(Object? lat, Object? lng) =>
      lat is num &&
      lng is num &&
      lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180;
  static bool freshFix(DateTime timestamp, DateTime now) {
    final age = now.difference(timestamp);
    return age >= const Duration(seconds: -30) &&
        age <= const Duration(minutes: 2);
  }

  static bool mayTrack({
    required bool sharing,
    required bool authenticated,
    required bool active,
    required bool owner,
    required bool serverConfirmed,
  }) => sharing && authenticated && active && owner && serverConfirmed;
  static String smsStatus({
    required bool accepted,
    required bool composerOpened,
  }) {
    if (accepted) {
      return 'SMS request accepted by the phone. Recipient delivery is not confirmed.';
    }
    if (composerOpened) {
      return 'Messaging app opened. Tap Send there; delivery is not confirmed.';
    }
    return 'SMS not confirmed. Call your contact or try the messaging app.';
  }
}
