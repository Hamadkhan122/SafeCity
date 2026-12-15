import 'package:flutter/material.dart';
import '../theme/app_appearance.dart';

class AppearanceSettings extends StatefulWidget {
  const AppearanceSettings({super.key});
  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  bool _busy = false;

  Future<void> _save({ThemeMode? mode, int? percent}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await AppAppearance.update(mode: mode, percent: percent);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save appearance. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<AppearancePreferences>(
    valueListenable: AppAppearance.preferences,
    builder: (context, prefs, _) {
      final theme = Theme.of(context);
      final sizes = AppearancePreferences.sizes;
      final index = sizes.indexOf(prefs.percent);
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('App Theme', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final mode in ThemeMode.values)
                    ChoiceChip(
                      label: Text(switch (mode) {
                        ThemeMode.system => 'System',
                        ThemeMode.light => 'Light',
                        ThemeMode.dark => 'Dark',
                      }),
                      selected: prefs.mode == mode,
                      onSelected: _busy
                          ? null
                          : (selected) {
                              if (selected) {
                                _save(mode: mode);
                              }
                            },
                    ),
                ],
              ),
              const SizedBox(height: 20),
              Text('Text Size', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  IconButton.outlined(
                    tooltip: 'Decrease text size',
                    onPressed: _busy || index <= 0
                        ? null
                        : () => _save(percent: sizes[index - 1]),
                    icon: const Icon(Icons.remove),
                  ),
                  Text('${prefs.percent}%', style: theme.textTheme.titleMedium),
                  IconButton.outlined(
                    tooltip: 'Increase text size',
                    onPressed: _busy || index >= sizes.length - 1
                        ? null
                        : () => _save(percent: sizes[index + 1]),
                    icon: const Icon(Icons.add),
                  ),
                  TextButton(
                    onPressed: _busy || prefs.percent == 100
                        ? null
                        : () => _save(percent: 100),
                    child: const Text('Reset size'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Preview: Stay aware. Stay safe.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 4),
              const Text(
                'Applies across SafeCity and works with your device text settings.',
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => _save(mode: ThemeMode.system, percent: 100),
                child: const Text('Reset appearance'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
