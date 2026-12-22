import 'evaluation_firebase.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AnalyticsEvent {
  loginSuccess('login_success'),
  signupSuccess('signup_success'),
  homeOpened('home_opened'),
  mapOpened('map_opened'),
  reportOpened('report_opened'),
  profileOpened('profile_opened'),
  heatmapViewed('heatmap_viewed'),
  reportSubmitted('report_submitted'),
  reportVerified('report_verified'),
  reportRejected('report_rejected'),
  locationSearch('location_search'),
  routeRequested('route_requested'),
  settingsOpened('settings_opened');

  const AnalyticsEvent(this.eventName);

  final String eventName;
}

class AnalyticsService {
  AnalyticsService._();

  static const _key = 'safecity.analytics.consent.v1';

  static final enabled = ValueNotifier<bool>(false);
  static final busy = ValueNotifier<bool>(false);

  static bool get supported =>
      !EvaluationFirebase.enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static FirebaseAnalytics get _analytics => FirebaseAnalytics.instance;

  static Future<void> init() async {
    if (!supported) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      await setEnabled(prefs.getBool(_key) ?? false);
    } catch (_) {
      enabled.value = false;
      debugPrint('SafeCity: Analytics initialization unconfirmed');
    }
  }

  static Future<void> setEnabled(bool value) async {
    if (!supported || busy.value) return;

    busy.value = true;
    enabled.value = false;

    try {
      final prefs = await SharedPreferences.getInstance();

      if (!value) {
        await _analytics.setAnalyticsCollectionEnabled(false);
      }

      if (!await prefs.setBool(_key, value)) {
        throw StateError('Consent preference not saved');
      }

      await _analytics.setConsent(
        analyticsStorageConsentGranted: value,
        adStorageConsentGranted: false,
        adUserDataConsentGranted: false,
        adPersonalizationSignalsConsentGranted: false,
      );

      await _analytics.setAnalyticsCollectionEnabled(value);

      enabled.value = value;
    } catch (_) {
      enabled.value = false;

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_key, false);
        await _analytics.setAnalyticsCollectionEnabled(false);
        await _analytics.setConsent(
          analyticsStorageConsentGranted: false,
          adStorageConsentGranted: false,
          adUserDataConsentGranted: false,
          adPersonalizationSignalsConsentGranted: false,
        );
      } catch (_) {
        debugPrint('SafeCity: Analytics disable unconfirmed');
      }

      rethrow;
    } finally {
      busy.value = false;
    }
  }

  static Future<void> log(AnalyticsEvent event) async {
    if (!supported || !enabled.value || busy.value) return;

    try {
      await _analytics.logEvent(name: event.eventName);
    } catch (_) {
      debugPrint('SafeCity: Analytics event unavailable');
    }
  }
}
