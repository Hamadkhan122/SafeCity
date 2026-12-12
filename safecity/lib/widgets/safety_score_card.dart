import 'package:flutter/material.dart';

import '../services/safety_score_service.dart';

/// Compact card shown on the map: "Area Safety 82 · Safe".
/// Tap -> expands to show category breakdown.
class SafetyScoreCard extends StatelessWidget {
  final String title;
  final int score;
  final SafetyLevel level;
  final String subtitle;
  final VoidCallback? onTap;

  const SafetyScoreCard({
    super.key,
    required this.title,
    required this.score,
    required this.level,
    required this.subtitle,
    this.onTap,
  });

  Color _riskInk(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    switch (level) {
      case SafetyLevel.safe:
        return dark ? const Color(0xff86EFAC) : const Color(0xff166534);
      case SafetyLevel.moderate:
        return dark ? const Color(0xffFCD34D) : const Color(0xff92400E);
      case SafetyLevel.unsafe:
        return dark ? const Color(0xffFCA5A5) : const Color(0xffB91C1C);
    }
  }

  String get _label {
    switch (level) {
      case SafetyLevel.safe:
        return 'Low reported risk';
      case SafetyLevel.moderate:
        return 'Moderate';
      case SafetyLevel.unsafe:
        return 'High reported risk';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = _riskInk(context);
    return Material(
      color: colors.surface,
      elevation: 1,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: ink, width: 2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 5,
                  ),
                  child: Text(
                    '$score/100',
                    style: TextStyle(
                      color: ink,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$title · $_label',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: ink,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(
                  Icons.chevron_right,
                  color: colors.onSurfaceVariant,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet with full breakdown for a point (used on long-press and
/// when the user taps the card).
Future<void> showSafetyDetailsSheet({
  required BuildContext context,
  required String title,
  required SafetyResult result,
  double radiusMeters = SafetyScoreService.defaultRadiusMeters,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) {
      final colors = Theme.of(sheetContext).colorScheme;
      final dark = Theme.of(sheetContext).brightness == Brightness.dark;
      final riskInk = switch (result.level) {
        SafetyLevel.safe =>
          dark ? const Color(0xff86EFAC) : const Color(0xff166534),
        SafetyLevel.moderate =>
          dark ? const Color(0xffFCD34D) : const Color(0xff92400E),
        SafetyLevel.unsafe =>
          dark ? const Color(0xffFCA5A5) : const Color(0xffB91C1C),
      };
      final entries = result.categoryCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      return SafeArea(
        child: FractionallySizedBox(
          heightFactor: .75,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 28),
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  Text(
                    "${result.score}",
                    style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.bold,
                      color: riskInk,
                    ),
                  ),
                  Text(
                    "/ 100  ·  ${result.label}",
                    style: TextStyle(fontSize: 16, color: riskInk),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                "${result.incidentCount} incident(s) within "
                "${SafetyScoreService.formatRadius(radiusMeters)}",
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 14),
              if (entries.isEmpty)
                const Text("No reported incidents nearby.")
              else
                ...entries.map(
                  (e) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      children: [
                        Expanded(child: Text(e.key)),
                        Text(
                          "${e.value}",
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Text(
                "Report-based estimate, not a guarantee of safety. "
                "Score considers severity, time, distance and incident status.",
                style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    },
  );
}
