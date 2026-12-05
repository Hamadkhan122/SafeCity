import 'package:flutter/material.dart';

import '../services/analytics_service.dart';

class AnalyticsConsentTile extends StatelessWidget {
  const AnalyticsConsentTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AnalyticsService.enabled,
      builder: (context, enabled, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: AnalyticsService.busy,
          builder: (context, busy, _) {
            return SwitchListTile.adaptive(
              secondary: const Icon(Icons.analytics_outlined),
              title: const Text(
                'Usage analytics',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                busy
                    ? 'Updating preference...'
                    : 'Optional usage and device statistics '
                          'to improve SafeCity. No advertising.',
                style: const TextStyle(fontSize: 12),
              ),
              value: enabled,
              onChanged: busy || !AnalyticsService.supported
                  ? null
                  : (value) async {
                      try {
                        await AnalyticsService.setEnabled(value);

                        if (value) {
                          await AnalyticsService.log(
                            AnalyticsEvent.settingsOpened,
                          );
                        }
                      } catch (_) {
                        if (!context.mounted) return;

                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Analytics preference not confirmed. '
                              'Please retry.',
                            ),
                          ),
                        );
                      }
                    },
            );
          },
        );
      },
    );
  }
}
