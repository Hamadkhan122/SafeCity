import 'package:flutter/material.dart';

import '../services/performance_service.dart';

class PerformanceConsentTile extends StatelessWidget {
  const PerformanceConsentTile({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: PerformanceService.enabled,
      builder: (context, enabled, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: PerformanceService.busy,
          builder: (context, busy, _) {
            return SwitchListTile.adaptive(
              secondary: const Icon(Icons.speed_rounded),
              title: const Text(
                'Performance monitoring',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                busy
                    ? 'Updating preference...'
                    : 'Share optional speed and performance diagnostics.',
                style: const TextStyle(fontSize: 12),
              ),
              value: enabled,
              onChanged: busy || !PerformanceService.ready
                  ? null
                  : (value) async {
                      try {
                        await PerformanceService.setEnabled(value);

                        if (!context.mounted) return;

                        final confirmed =
                            PerformanceService.enabled.value == value;

                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              !confirmed
                                  ? 'Preference not confirmed. Please retry.'
                                  : value
                                  ? 'Performance monitoring enabled.'
                                  : 'Performance monitoring disabled.',
                            ),
                          ),
                        );
                      } catch (_) {
                        if (!context.mounted) return;

                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Unable to confirm preference. Please retry.',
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
