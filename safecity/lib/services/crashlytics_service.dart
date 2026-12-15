import 'dart:async';

import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:flutter/foundation.dart';

class CrashlyticsService {
  CrashlyticsService._();

  static final enabled = ValueNotifier<bool>(false);
  static final busy = ValueNotifier<bool>(false);

  static bool _initialized = false;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static FirebaseCrashlytics get _sdk => FirebaseCrashlytics.instance;

  static Future<void> init() async {
    if (!supported || _initialized) return;

    try {
      enabled.value = _sdk.isCrashlyticsCollectionEnabled;

      final previousFlutterHandler = FlutterError.onError;
      final previousPlatformHandler = PlatformDispatcher.instance.onError;

      FlutterError.onError = (details) {
        previousFlutterHandler?.call(details);

        unawaited(record('Flutter framework error', details.stack));
      };

      PlatformDispatcher.instance.onError = (error, stack) {
        unawaited(record('Unhandled asynchronous error', stack, fatal: true));

        return previousPlatformHandler?.call(error, stack) ?? false;
      };

      _initialized = true;
    } catch (_) {
      enabled.value = false;
      debugPrint('SafeCity: Crashlytics initialization failed');
    }
  }

  static Future<void> setEnabled(bool value) async {
    if (!supported || !_initialized || busy.value) return;

    busy.value = true;

    try {
      if (value && !enabled.value) {
        await _sdk.deleteUnsentReports();
      }

      await _sdk.setCrashlyticsCollectionEnabled(value);
      enabled.value = value;
    } finally {
      busy.value = false;
    }
  }

  static Future<void> record(
    String label,
    StackTrace? stack, {
    bool fatal = false,
  }) async {
    if (!supported || !enabled.value || busy.value) return;

    try {
      await _sdk.recordError(label, stack, fatal: fatal);
    } catch (_) {
      debugPrint('SafeCity: Crash report unavailable');
    }
  }

  static Future<void> testReport() async {
    if (!const bool.fromEnvironment('SAFECITY_CRASH_TEST')) {
      return;
    }

    await record('SafeCity controlled non-fatal test', StackTrace.current);
  }
}
