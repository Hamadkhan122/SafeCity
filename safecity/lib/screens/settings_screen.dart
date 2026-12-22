import '../widgets/pakistan_map_backdrop.dart';
import '../widgets/appearance_settings.dart';
import '../theme/app_appearance.dart';
import 'dart:async';

import '../services/sos_push_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/settings_service.dart';
import '../services/accident_detection_service.dart';
import '../services/route_demo_access.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ai_test_lab_screen.dart';
import 'login_screen.dart';
import 'sos_screen.dart';
import '../widgets/analytics_consent_tile.dart';
import '../services/analytics_service.dart';
import '../widgets/crashlytics_consent_tile.dart';
import '../widgets/performance_consent_tile.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  bool _busy = false;
  String? _error;
  ThemeData get _theme => _dark ? AppTheme.dark : AppTheme.light;
  ColorScheme get _colors => _theme.colorScheme;
  late final Listenable _settings = Listenable.merge([
    AppSettings.accidentDetection,
    AppSettings.sensitivity,
    AppSettings.sosCountdown,
    AppSettings.liveLocationSharing,
    AppSettings.incidentAlerts,
    AppSettings.loadFailed,
    AccidentDetectionService.status,
  ]);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not complete the change. Check the current setting and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<int?> _chooseSensitivity({required bool enabling}) {
    int selected = AppSettings.sensitivity.value;
    return showDialog<int>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _theme,
        child: StatefulBuilder(
          builder: (context, update) => AlertDialog(
            title: Text(
              enabling ? 'Enable accident detection?' : 'Detection sensitivity',
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Motion sensors can detect sudden impacts while the app is active. False alarms and missed impacts are possible. An actual alert may send SOS after the countdown.',
                  ),
                  const SizedBox(height: 20),
                  Text(
                    AppSettings.sensitivityLabels[selected],
                    style: TextStyle(
                      color: _colors.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 20,
                    ),
                  ),
                  Slider(
                    value: selected.toDouble(),
                    min: 0,
                    max: 2,
                    divisions: 2,
                    label: AppSettings.sensitivityLabels[selected],
                    onChanged: (v) => update(() => selected = v.round()),
                  ),
                  const Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    children: [Text('Low'), Text('Medium'), Text('High')],
                  ),
                  const SizedBox(height: 8),
                  const Text('Higher sensitivity reacts to smaller impacts.'),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, selected),
                child: Text(enabling ? 'Enable' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _changeDetection(bool enabled) => _run(() async {
    if (!enabled) {
      await AppSettings.setAccidentDetection(false);
      return;
    }
    final chosen = await _chooseSensitivity(enabling: true);
    if (chosen == null || !mounted) return;
    await AppSettings.setSensitivity(chosen);
    await AppSettings.setAccidentDetection(true);
  });

  Future<void> _changeSensitivity() => _run(() async {
    final chosen = await _chooseSensitivity(enabling: false);
    if (chosen != null && mounted) {
      await AppSettings.setSensitivity(chosen);
    }
  });

  Future<void> _changeCountdown() => _run(() async {
    final selected = await showDialog<int>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _theme,
        child: SimpleDialog(
          title: const Text('SOS countdown'),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                'Time to cancel a possible accident alert before the SOS workflow starts.',
              ),
            ),
            for (final seconds in AppSettings.countdownOptions)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, seconds),
                child: Row(
                  children: [
                    Icon(
                      AppSettings.sosCountdown.value == seconds
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: _colors.primary,
                    ),
                    const SizedBox(width: 14),
                    Text('$seconds seconds'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    if (selected != null && mounted) {
      await AppSettings.setSosCountdown(selected);
    }
  });

  Future<void> _preview() async {
    await AccidentDetectionService.withoutDispatch(() => showDialog<void>(
      context: context,
      builder: (_) => Theme(
        data: _theme,
        child: _AccidentPreview(seconds: AppSettings.sosCountdown.value),
      ),
    ));
  }

  Future<void> _sensorTest() async {
    await AccidentDetectionService.withoutDispatch(() => showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Motion sensor test'),
        content: AnimatedBuilder(
          animation: Listenable.merge([
            AccidentDetectionService.status,
            AccidentDetectionService.latestG,
          ]),
          builder: (context, _) {
            final reading = AccidentDetectionService.latestG.value;
            final threshold = AccidentDetectionService
                .thresholdsG[AppSettings.sensitivity.value];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(AccidentDetectionService.status.value),
                const SizedBox(height: 10),
                Text(reading == null ? '— g' : '${reading.toStringAsFixed(2)} g',
                    style: Theme.of(context).textTheme.headlineMedium),
                Text('Selected impact threshold: ${threshold.toStringAsFixed(1)} g'),
                const SizedBox(height: 12),
                const Text('Gently move the phone to check live readings. Do not drop or strike it. No SOS can be sent from this test.'),
              ],
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Done'),
          ),
        ],
      ),
    ));
  }

  Future<void> _logout() => _run(() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _theme,
        child: AlertDialog(
          title: const Text('Sign out?'),
          content: const Text(
            'You can sign in again to access your account. Device preferences are retained.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
              ),
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await SosPushService.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (_) => false,
    );
  });

  void _info(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Theme(
        data: _theme,
        child: AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  void _open(Widget screen) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    return Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: theme.scaffoldBackgroundColor,
          foregroundColor: _colors.onSurface,
          systemOverlayStyle: _dark
              ? SystemUiOverlayStyle.light
              : SystemUiOverlayStyle.dark,
          title: Text(
            'Settings',
            style: TextStyle(
              color: _colors.onSurface,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          actions: [
            IconButton(
              tooltip: _dark ? 'Light mode' : 'Dark mode',
              onPressed: () => AppAppearance.toggle(context),
              icon: Icon(
                _dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
            const SizedBox(width: 6),
          ],
        ),
        body: PakistanMapBackdrop(
          child: SafeArea(
          top: false,
          child: AnimatedBuilder(
            animation: _settings,
            builder: (context, _) {
              final detection = AppSettings.accidentDetection.value;
              final alerts = AppSettings.incidentAlerts.value;
              final sharing = AppSettings.liveLocationSharing.value;
              final loadFailed = AppSettings.loadFailed.value;
              final enabled = !_busy && !loadFailed;
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  _header(detection, alerts, sharing, loadFailed),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: LinearProgressIndicator(),
                    ),
                  if (loadFailed || _error != null) ...[
                    const SizedBox(height: 12),
                    _group([
                      ListTile(
                        leading: Icon(
                          Icons.error_outline,
                          color: _colors.error,
                        ),
                        title: Text(
                          loadFailed
                              ? 'Device preferences unavailable'
                              : 'Change not completed',
                        ),
                        subtitle: Text(
                          loadFailed
                              ? 'Displayed values may be defaults. Reload before changing settings.'
                              : _error!,
                        ),
                        trailing: loadFailed
                            ? TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _run(AppSettings.load),
                                child: const Text('Retry'),
                              )
                            : null,
                      ),
                    ]),
                  ],
                  _section('Appearance', 'Theme and readability'),
                  const AppearanceSettings(),
                  _section('Safety', 'Detection and emergency response'),
                  _group([
                    _switch(
                      Icons.car_crash_outlined,
                      AppColors.danger,
                      'Accident detection',
                      detection
                          ? '${AccidentDetectionService.status.value} · ${AppSettings.sensitivityLabels[AppSettings.sensitivity.value]}'
                          : 'Detect sudden impacts while the app is active',
                      detection,
                      enabled ? _changeDetection : null,
                    ),
                    if (detection)
                      _tile(
                        Icons.tune,
                        AppColors.warning,
                        'Detection sensitivity',
                        AppSettings.sensitivityLabels[AppSettings
                            .sensitivity
                            .value],
                        enabled ? _changeSensitivity : null,
                      ),
                    _tile(
                      Icons.sensors,
                      AppColors.primary,
                      'Motion sensor test',
                      'Live readings · automatic SOS blocked',
                      enabled ? _sensorTest : null,
                    ),
                    _tile(
                      Icons.play_circle_outline,
                      AppColors.primary,
                      'Test accident alert',
                      'Safe countdown demo · no SOS sent',
                      enabled ? _preview : null,
                    ),
                    _tile(
                      Icons.timer_outlined,
                      const Color(0xFF8B5CF6),
                      'SOS countdown',
                      '${AppSettings.sosCountdown.value} seconds before automatic SOS workflow',
                      enabled ? _changeCountdown : null,
                    ),
                  ]),
                  _section(
                    'Location & alerts',
                    'Control sharing and incident notifications',
                  ),
                  _group([
                    _switch(
                      Icons.share_location,
                      AppColors.secondary,
                      'Live location sharing',
                      'Allow live location in an active emergency chat',
                      sharing,
                      enabled
                          ? (v) => _run(
                              () => AppSettings.setLiveLocationSharing(v),
                            )
                          : null,
                    ),
                    _switch(
                      Icons.notifications_active_outlined,
                      AppColors.primary,
                      'Incident alerts',
                      'Request nearby alerts · depends on Android permissions and service availability',
                      alerts,
                      enabled
                          ? (v) => _run(() => AppSettings.setIncidentAlerts(v))
                          : null,
                    ),
                  ]),
                  _section('Emergency', 'Your trusted contact'),
                  _group([
                    _tile(
                      Icons.contact_emergency_outlined,
                      AppColors.danger,
                      'Emergency contact',
                      'Manage your SOS contact',
                      _busy ? null : () => _open(const SosScreen()),
                    ),
                  ]),
                  _section('Privacy', 'Control optional data collection'),
                  _group([
                    const AnalyticsConsentTile(),
                    const CrashlyticsConsentTile(),
                    const PerformanceConsentTile(),
                  ]),
                  ValueListenableBuilder<DemoAccessState>(
                    valueListenable: RouteDemoAccess.state,
                    builder: (context, access, _) {
                      if (!access.authorized) return const SizedBox.shrink();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _section(
                            'Authorized testing',
                            'Local route simulation',
                          ),
                          _group([
                            _switch(
                              Icons.science_outlined,
                              _colors.primary,
                              'Demo Mode',
                              access.enabled
                                  ? 'ON · Local test incidents only. Switch off when done.'
                                  : 'OFF · Enable the Route Test Lab for this session',
                              access.enabled,
                              access.checking && !access.enabled
                                  ? null
                                  : (value) async {
                                      final ok =
                                          await RouteDemoAccess.setEnabled(
                                            value,
                                          );
                                      if (!context.mounted || ok) return;
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Demo access could not be verified. Check your connection and sign in again.',
                                          ),
                                        ),
                                      );
                                    },
                            ),
                          ]),
                        ],
                      );
                    },
                  ),
                  _section('General', 'Tools and app information'),
                  _group([
                    _tile(
                      Icons.science_outlined,
                      const Color(0xFF8B5CF6),
                      'AI Test Lab',
                      'Test photo verification without submitting a report',
                      _busy ? null : () => _open(const AiTestLabScreen()),
                    ),
                    _tile(
                      Icons.privacy_tip_outlined,
                      AppColors.primary,
                      'Privacy & data use',
                      'Learn how SafeCity uses information',
                      _busy
                          ? null
                          : () => _info(
                              'Privacy & data use',
                              'Location supports incident reports, area scores, nearby alerts and emergency features. Account information and reports are stored using Firebase; report images use the configured image storage service. Live location sharing can be controlled here. Device preferences are stored locally.\n\nThis summary describes app features, not a verified backend privacy policy. Access controls and data retention require a separate backend review.',
                            ),
                    ),
                    _tile(
                      Icons.info_outline,
                      AppColors.primary,
                      'About SafeCity',
                      'Version 1.0.0 · FYP project',
                      _busy
                          ? null
                          : () => _info(
                              'About SafeCity',
                              'SafeCity\nVersion 1.0.0\n\nCommunity-driven incident reporting and safety information.\nCOMSATS University Islamabad, Abbottabad Campus.\n\nSafety estimates and automated detection are advisory, not guarantees of safety or emergency response.',
                            ),
                    ),
                  ]),
                  const SizedBox(height: 20),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _logout,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: _colors.error,
                      side: BorderSide(color: _colors.error),
                    ),
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Appearance preferences are saved on this device and apply across SafeCity.',
                    style: TextStyle(
                      color: _colors.onSurfaceVariant,
                      fontSize: 12,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              );
            },
          ),
          ),
        ),
      ),
    );
  }

  // SafeCity Phase 2 polish
  Widget _header(bool detection, bool alerts, bool sharing, bool failed) =>
      Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _colors.surface,
          border: Border.all(color: _colors.outlineVariant),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.shield_outlined, color: _colors.primary, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Your safety controls',
                    style: TextStyle(
                      color: _colors.onSurface,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Personalize how SafeCity responds and keeps you informed.',
              style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 8),
            if (failed)
              Text(
                'Preference status unavailable',
                style: TextStyle(color: _colors.onSurface),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _status('Detection', detection),
                  _status('Alerts', alerts),
                  _status('Sharing', sharing),
                ],
              ),
          ],
        ),
      );
  Widget _status(String label, bool value) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
    decoration: BoxDecoration(
      color: _colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      '$label ${value ? 'on' : 'off'}',
      style: TextStyle(color: _colors.onSurface, fontSize: 12),
    ),
  );
  Widget _section(String title, String subtitle) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: _colors.onSurface,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          subtitle,
          style: TextStyle(color: _colors.onSurfaceVariant, fontSize: 12),
        ),
      ],
    ),
  );
  Widget _group(List<Widget> children) => Card(
    color: _colors.surface.withValues(alpha: .76),
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (var i = 0; i < children.length; i++) ...[
          children[i],
          if (i < children.length - 1) const Divider(indent: 68, endIndent: 12),
        ],
      ],
    ),
  );
  Widget _leading(IconData icon, Color accent) => Container(
    width: 42,
    height: 42,
    decoration: BoxDecoration(
      color: accent.withValues(alpha: .13),
      borderRadius: BorderRadius.circular(13),
    ),
    child: Icon(
      icon,
      color: _dark ? Color.lerp(accent, Colors.white, .3) : accent,
      size: 22,
    ),
  );
  Widget _tile(
    IconData icon,
    Color accent,
    String title,
    String subtitle,
    VoidCallback? tap,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    enabled: tap != null,
    leading: _leading(icon, accent),
    title: Text(
      title,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
    trailing: Icon(Icons.chevron_right, color: _colors.onSurfaceVariant),
    onTap: tap,
  );
  Widget _switch(
    IconData icon,
    Color accent,
    String title,
    String subtitle,
    bool value,
    ValueChanged<bool>? change,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
    enabled: change != null,
    leading: _leading(icon, accent),
    title: Text(
      title,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
    ),
    subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
    trailing: Switch(value: value, onChanged: change),
    onTap: change == null ? null : () => change(!value),
  );
}

/// Standalone UI demonstration; no real emergency actions are available.
class _AccidentPreview extends StatefulWidget {
  const _AccidentPreview({required this.seconds});
  final int seconds;
  @override
  State<_AccidentPreview> createState() => _AccidentPreviewState();
}

class _AccidentPreviewState extends State<_AccidentPreview> {
  late int _left = widget.seconds;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    AnalyticsService.log(AnalyticsEvent.settingsOpened);
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _left--);
      if (_left <= 0) timer.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Accident alert demo'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Simulation only. No message or location will be sent.'),
          const SizedBox(height: 20),
          SizedBox(
            width: 84,
            height: 84,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: _left / widget.seconds,
                    strokeWidth: 7,
                    color: color.error,
                  ),
                ),
                Text(
                  '$_left',
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            _left == 0
                ? 'Demo completed. In a real alert the SOS workflow would start.'
                : 'This is how much time you would have to cancel.',
          ),
        ],
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_left == 0 ? 'Done' : 'Cancel demo'),
        ),
      ],
    );
  }
}
