import 'package:flutter/material.dart';

/// Controlled, theme-aware selector. External resets do not recreate the form.
class LabeledChoice extends StatelessWidget {
  const LabeledChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.disabledValues = const {},
    this.showLabel = true,
  });

  final String label;
  final bool showLabel; // Phase 45 polish: optional visible label
  final String value;
  final Map<String, String> options;
  final ValueChanged<String>? onChanged;
  final Set<String> disabledValues;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: showLabel ? null : label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showLabel) ...[
            Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
          ],
          InputDecorator(
            isEmpty: false,
            decoration: InputDecoration(
              enabled: onChanged != null,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 4,
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                isExpanded: true,
                value: value,
                itemHeight: null,
                menuMaxHeight: 360,
                onChanged: onChanged == null
                    ? null
                    : (v) {
                        if (v != null) onChanged!(v);
                      },
                items: [
                  for (final entry in options.entries)
                    DropdownMenuItem<String>(
                      value: entry.key,
                      enabled: !disabledValues.contains(entry.key),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(entry.value),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
