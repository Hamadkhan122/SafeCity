import 'evaluation_firebase.dart';
import 'dart:async';

import 'package:firebase_performance/firebase_performance.dart';
import 'package:flutter/foundation.dart';

enum PerformanceOperation {
  login('login_duration'),
  incidentSubmission('incident_submission_duration'),
  aiVerification('ai_verification_duration'),
  routeCalculation('route_calculation_duration'),
  mapLoading('map_loading_duration'),
  heatmapLoading('heatmap_loading_duration');

  const PerformanceOperation(this.traceName);

  final String traceName;
}

class PerformanceService {
  PerformanceService._();

  static final enabled = ValueNotifier<bool>(false);
  static final busy = ValueNotifier<bool>(false);

  static bool _initialized = false;
  static int _consentVersion = 0;

  static bool get supported =>
      !EvaluationFirebase.enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get ready => supported && _initialized;

  static FirebasePerformance get _sdk => FirebasePerformance.instance;

  static Future<void> init() async {
    if (!supported || _initialized) return;

    try {
      enabled.value = await _sdk.isPerformanceCollectionEnabled();

      _initialized = true;
    } catch (_) {
      enabled.value = false;

      debugPrint('SafeCity: Performance initialization failed');
    }
  }

  static Future<void> setEnabled(bool value) async {
    if (!ready || busy.value) return;

    busy.value = true;
    _consentVersion++;

    try {
      await _sdk.setPerformanceCollectionEnabled(value);

      enabled.value = await _sdk.isPerformanceCollectionEnabled();
    } catch (_) {
      enabled.value = false;
      rethrow;
    } finally {
      busy.value = false;
    }
  }

  static VoidCallback begin(PerformanceOperation operation) {
    if (!ready || !enabled.value || busy.value) {
      return () {};
    }

    final completion = Completer<void>();

    unawaited(measure<void>(operation, () => completion.future));

    return () {
      if (!completion.isCompleted) {
        completion.complete();
      }
    };
  }

  static Future<T> measure<T>(
    PerformanceOperation operation,
    Future<T> Function() action,
  ) async {
    if (!ready || !enabled.value || busy.value) {
      return await action();
    }

    final consentVersion = _consentVersion;
    Trace? trace;

    try {
      final newTrace = _sdk.newTrace(operation.traceName);

      await newTrace.start();

      trace = newTrace;
    } catch (_) {
      debugPrint('SafeCity: Performance trace unavailable');
    }

    try {
      return await action();
    } finally {
      if (trace != null &&
          enabled.value &&
          !busy.value &&
          consentVersion == _consentVersion) {
        try {
          await trace.stop();
        } catch (_) {
          debugPrint('SafeCity: Performance trace failed');
        }
      }
    }
  }
}
