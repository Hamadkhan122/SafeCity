import 'package:flutter/material.dart';

import '../services/crashlytics_service.dart';

class CrashlyticsConsentTile extends StatelessWidget {
  const CrashlyticsConsentTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CrashlyticsService.enabled,
      builder: (context, enabled, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: CrashlyticsService.busy,
          builder: (context, busy, _) {
            return Column(
              children: [
                SwitchListTile.adaptive(
                  secondary: const Icon(Icons.bug_report_outlined),
                  title: const Text(
                    'Crash reporting',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    busy
                        ? 'Updating preference...'
                        : 'Share optional crash diagnostics. '
                              'Turning off fully applies after '
                              'restarting the app.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  value: enabled,
                  onChanged: busy || !CrashlyticsService.supported
                      ? null
                      : (value) async {
                          try {
                            await CrashlyticsService.setEnabled(value);

                            if (!context.mounted) return;

                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  CrashlyticsService.enabled.value
                                      ? 'Crash reporting enabled.'
                                      : 'Crash reporting off. '
                                            'Restart SafeCity.',
                                ),
                              ),
                            );
                          } catch (_) {
                            if (!context.mounted) return;

                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Preference not confirmed. '
                                  'Please retry.',
                                ),
                              ),
                            );
                          }
                        },
                ),
                if (const bool.fromEnvironment('SAFECITY_CRASH_TEST'))
                  TextButton.icon(
                    onPressed: enabled && !busy
                        ? () async {
                            await CrashlyticsService.testReport();
                          }
                        : null,
                    icon: const Icon(Icons.science_outlined),
                    label: const Text('Send test diagnostic'),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
