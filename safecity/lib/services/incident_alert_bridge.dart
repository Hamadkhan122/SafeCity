import 'evaluation_firebase.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'settings_service.dart';

/// Keeps the existing Android Firestore alert service; no FCM is added.
class IncidentAlertBridge {
  IncidentAlertBridge._();
  static const _channel = MethodChannel('safecity/alerts');
  static bool _initialized = false;
  static bool? _lastEnabled;
  static Future<void> _pending = Future<void>.value();

  static void init() {
    if (EvaluationFirebase.enabled || _initialized ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    _initialized = true;
    AppSettings.incidentAlerts.addListener(_sync);
    FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges().listen((_) => _sync());
    _sync();
  }

  static void _sync() {
    _pending = _pending.then((_) async {
      try {
        final enabled =
            AppSettings.incidentAlerts.value &&
            FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser != null;
        if (_lastEnabled == enabled) return;
        await _channel.invokeMethod<void>(enabled ? 'start' : 'stop');
        _lastEnabled = enabled;
      } catch (e) {
        debugPrint('Incident alert service unavailable: ${e.runtimeType}');
      }
    });
  }
}
