import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Existing Android preference contract. Values are published to listeners
/// only after the native save acknowledges the write.
class AppSettings {
  AppSettings._();

  static const sensitivityLabels = ['Low', 'Medium', 'High'];
  static const countdownOptions = [5, 10, 15, 30];
  static final accidentDetection = ValueNotifier<bool>(false);
  static final sensitivity = ValueNotifier<int>(1);
  static final sosCountdown = ValueNotifier<int>(15);
  static final liveLocationSharing = ValueNotifier<bool>(true);
  static final incidentAlerts = ValueNotifier<bool>(true);
  static final loadFailed = ValueNotifier<bool>(false);
  static const _channel = MethodChannel('safecity/prefs');

  static int normalizeSensitivity(int value) => value.clamp(0, 2).toInt();
  static int normalizeCountdown(int value) =>
      countdownOptions.contains(value) ? value : 15;

  static Future<void> load() async {
    try {
      final raw = await _channel.invokeMethod<Map>('getAll');
      if (raw == null) {
        throw StateError('Settings storage returned no data');
      }
      final m = Map<String, dynamic>.from(raw);
      bool b(String k, bool d) => m[k] is bool ? m[k] as bool : d;
      int i(String k, int d) => m[k] is int ? m[k] as int : d;
      sensitivity.value = normalizeSensitivity(i('sensitivity', 1));
      sosCountdown.value = normalizeCountdown(i('sosCountdown', 15));
      liveLocationSharing.value = b('liveLocationSharing', true);
      incidentAlerts.value = b('incidentAlerts', true);
      accidentDetection.value = b('accidentDetection', false);
      loadFailed.value = false;
    } catch (e) {
      loadFailed.value = true;
      debugPrint('Settings load failed: ${e.runtimeType}');
    }
  }

  static Future<void> _save<T>(
    String key,
    T value,
    String method,
    ValueNotifier<T> notifier,
  ) async {
    final result = await _channel.invokeMethod<Object?>(method, {
      'key': key,
      'value': value,
    });
    // Existing native implementations may acknowledge with null or true.
    if (result == false) {
      throw StateError('Settings storage rejected the write');
    }
    notifier.value = value;
  }

  static Future<void> setAccidentDetection(bool v) =>
      _save('accidentDetection', v, 'setBool', accidentDetection);
  static Future<void> setSensitivity(int v) =>
      _save('sensitivity', normalizeSensitivity(v), 'setInt', sensitivity);
  static Future<void> setSosCountdown(int v) =>
      _save('sosCountdown', normalizeCountdown(v), 'setInt', sosCountdown);
  static Future<void> setLiveLocationSharing(bool v) =>
      _save('liveLocationSharing', v, 'setBool', liveLocationSharing);
  static Future<void> setIncidentAlerts(bool v) =>
      _save('incidentAlerts', v, 'setBool', incidentAlerts);
}
