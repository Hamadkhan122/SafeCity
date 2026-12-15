// SafeCity Phase 2 polish
// SafeCity UI phase 2 — five labelled destinations, no decorative indicator dot.
import 'package:flutter/material.dart';

class PremiumBottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  const PremiumBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const items = [
      ('Home', Icons.home_outlined, Icons.home_rounded),
      ('Map', Icons.map_outlined, Icons.map_rounded),
      (
        'Report',
        Icons.add_location_alt_outlined,
        Icons.add_location_alt_rounded,
      ),
      ('SOS', Icons.sos, Icons.sos),
      ('More', Icons.menu, Icons.menu_open),
    ];
    return Material(
      color: colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.outlineVariant)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < items.length; i++)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: currentIndex == i,
                      label: items[i].$1,
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onTap(i),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 56),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: i == 3
                                        ? const Color(0xffB91C1C)
                                        : currentIndex == i
                                        ? colors.primaryContainer
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Icon(
                                    currentIndex == i
                                        ? items[i].$3
                                        : items[i].$2,
                                    size: 22,
                                    color: i == 3
                                        ? Colors.white
                                        : currentIndex == i
                                        ? colors.onPrimaryContainer
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  items[i].$1,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: currentIndex == i
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    color: i == 3
                                        ? (dark
                                              ? const Color(0xffFCA5A5)
                                              : const Color(0xffB91C1C))
                                        : currentIndex == i
                                        ? (dark
                                              ? const Color(0xffBFDBFE)
                                              : const Color(0xff1D4ED8))
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
