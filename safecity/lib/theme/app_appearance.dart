import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class AppearancePreferences {
  const AppearancePreferences({
    this.mode = ThemeMode.system,
    this.percent = 100,
  });
  final ThemeMode mode;
  final int percent;

  static const defaults = AppearancePreferences();
  static const sizes = [90, 100, 110, 120, 130, 140, 150];

  static AppearancePreferences decode(String? raw) {
    final parts = raw?.split(':') ?? const <String>[];
    if (parts.length != 2) return defaults;
    final mode = ThemeMode.values.firstWhere(
      (m) => m.name == parts[0],
      orElse: () => ThemeMode.system,
    );
    final size = int.tryParse(parts[1]);
    return AppearancePreferences(
      mode: mode,
      percent: sizes.contains(size) ? size! : 100,
    );
  }

  String encode() => '${mode.name}:$percent';
}

/// Local display preferences only; never writes safety settings or Firebase.
class AppAppearance {
  AppAppearance._();
  static const storageKey = 'safecity.appearance.v1';
  static final _preferences = ValueNotifier(AppearancePreferences.defaults);
  static ValueListenable<AppearancePreferences> get preferences => _preferences;
  static bool _saving = false;

  static Future<void> load() async {
    try {
      final store = await SharedPreferences.getInstance();
      _preferences.value = AppearancePreferences.decode(
        store.getString(storageKey),
      );
    } catch (error) {
      debugPrint('Appearance load failed: ${error.runtimeType}');
    }
  }

  static Future<void> update({ThemeMode? mode, int? percent}) async {
    if (_saving) throw StateError('Appearance save in progress');
    final old = _preferences.value;
    final next = AppearancePreferences(
      mode: mode ?? old.mode,
      percent: AppearancePreferences.sizes.contains(percent)
          ? percent!
          : old.percent,
    );
    if (next.encode() == old.encode()) return;
    _saving = true;
    try {
      final store = await SharedPreferences.getInstance();
      if (!await store.setString(storageKey, next.encode())) {
        throw StateError('Could not save appearance');
      }
      _preferences.value = next;
    } finally {
      _saving = false;
    }
  }

  static Future<void> toggle(BuildContext context) async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    try {
      await update(mode: dark ? ThemeMode.light : ThemeMode.dark);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save appearance. Try again.'),
          ),
        );
      }
    }
  }
}

/// Preserve Android's nonlinear accessibility scaling, then apply the user's
/// additional in-app size preference. Do not replace device text scaling.
class AppearanceTextScaler extends TextScaler {
  const AppearanceTextScaler(this.device, this.factor);
  final TextScaler device;
  final double factor;

  @override
  double scale(double fontSize) => device.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is AppearanceTextScaler &&
      other.device == device &&
      other.factor == factor;

  @override
  int get hashCode => Object.hash(device, factor);
}
