import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Explains the actual Live Map symbols. Category taps retain the original
/// highlight/filter behavior; the marker and route keys are informational.
class LegendDrawer extends StatelessWidget {
  final ValueChanged<String>? onSelect;
  final String? selected;
  final Map<String, int> counts;
  final bool? darkMode;
  final bool placesReady;
  final bool reportsReady;

  const LegendDrawer({
    super.key,
    this.onSelect,
    this.selected,
    this.counts = const {},
    this.darkMode,
    this.placesReady = true,
    this.reportsReady = true,
  });

  static const _places = [
    _LegendItem('Police Station', 'police', Icons.local_police_outlined),
    _LegendItem('Hospital', 'hospital', Icons.local_hospital_outlined),
    _LegendItem(
      'Fire Station',
      'firestation',
      Icons.local_fire_department_outlined,
    ),
  ];

  static const _incidents = [
    _LegendItem('Accident', 'accident', Icons.car_crash_outlined),
    _LegendItem('Fire', 'fire', Icons.local_fire_department_outlined),
    _LegendItem('Fight', 'fight', Icons.warning_amber_rounded),
    _LegendItem('Road Damage', 'road_damage', Icons.report_problem_outlined),
    _LegendItem('Harassment', 'harassment', Icons.gpp_maybe_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    final dark = darkMode ?? Theme.of(context).brightness == Brightness.dark;
    final theme = dark ? AppTheme.dark : AppTheme.light;
    final c = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.color ?? c.onSurfaceVariant;
    final width = (MediaQuery.sizeOf(context).width * 0.91)
        .clamp(0.0, 360.0)
        .toDouble();
    return Theme(
      data: theme,
      child: Drawer(
        width: width,
        elevation: 0,
        backgroundColor: theme.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadiusDirectional.only(
            topStart: Radius.circular(24),
            bottomStart: Radius.circular(24),
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: c.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.layers_outlined, color: c.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Map Legend',
                            style: TextStyle(
                              color: c.onSurface,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'Explore your map',
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close legend',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: Icon(Icons.close_rounded, color: c.onSurface),
                    ),
                  ],
                ),
              ),
              Divider(color: c.outline, height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: c.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.touch_app_outlined,
                              color: c.primary,
                              size: 21,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Tap a category to highlight its locations on the map. Counts show loaded data, not just markers on screen.',
                                style: TextStyle(
                                  color: c.onSurface,
                                  fontSize: 12,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      _heading(
                        c,
                        muted,
                        'Emergency services',
                        'Nearby places from the map search',
                      ),
                      _panel(c, [
                        for (final item in _places)
                          _categoryRow(c, muted, item, placesReady),
                      ]),
                      if (!placesReady)
                        _note(
                          muted,
                          'Place data may be incomplete or unavailable.',
                        ),
                      const SizedBox(height: 20),
                      _heading(
                        c,
                        muted,
                        'Reported incidents',
                        'Loaded public reports by category',
                      ),
                      _panel(c, [
                        for (final item in _incidents)
                          _categoryRow(c, muted, item, reportsReady),
                      ]),
                      if (!reportsReady)
                        _note(
                          muted,
                          'Report data may be cached or unavailable.',
                        ),
                      const SizedBox(height: 20),
                      _heading(
                        c,
                        muted,
                        'Map symbols',
                        'Other markers and grouped locations',
                      ),
                      _panel(c, [
                        _keyRow(
                          c,
                          muted,
                          const Icon(
                            Icons.location_on,
                            color: Color(0xff0080ff),
                            size: 27,
                          ),
                          'Blue pin',
                          'Your location or a searched place',
                        ),
                        _keyRow(
                          c,
                          muted,
                          const Icon(
                            Icons.location_on,
                            color: Color(0xff8B5CF6),
                            size: 27,
                          ),
                          'Purple pin',
                          'A location selected on the map',
                        ),
                        _keyRow(
                          c,
                          muted,
                          const Icon(
                            Icons.location_on,
                            color: Color(0xffEC4899),
                            size: 27,
                          ),
                          'Pink pin',
                          'A focused location from another screen',
                        ),
                        _keyRow(
                          c,
                          muted,
                          const Icon(
                            Icons.location_on,
                            color: Color(0xff16A34A),
                            size: 27,
                          ),
                          'Green pin',
                          'Reported cleared by community responses',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _cluster(const Color(0xffC2413B)),
                          'Incident cluster',
                          'Number of grouped incident reports',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _cluster(const Color(0xff2563EB)),
                          'Emergency cluster',
                          'Number of grouped emergency places',
                        ),
                      ]),
                      const SizedBox(height: 20),
                      _heading(
                        c,
                        muted,
                        'Route colors & safety',
                        'Selected route risk levels and alternatives',
                      ),
                      _panel(c, [
                        _keyRow(
                          c,
                          muted,
                          _line(Colors.greenAccent.shade400),
                          'Safe · 70–100',
                          'Lower estimated risk',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _line(Colors.amber),
                          'Moderate · 40–69',
                          'Moderate estimated risk',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _line(Colors.redAccent),
                          'Unsafe · 0–39',
                          'Higher estimated risk',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _line(const Color(0xff2563EB)),
                          'Blue route',
                          'Selected; report or clearance data unavailable',
                        ),
                        _keyRow(
                          c,
                          muted,
                          _line(Colors.grey.withValues(alpha: 0.7)),
                          'Grey route',
                          'Unselected alternative',
                        ),
                      ]),
                      _note(
                        muted,
                        'Safety scores are estimates based on available reports, not a guarantee of safety. A cleared report does not guarantee the area is safe.',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(ColorScheme c, Color muted, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              color: c.onSurface,
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 3),
          Text(subtitle, style: TextStyle(color: muted, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _panel(ColorScheme c, List<Widget> rows) {
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.outline),
      ),
      padding: const EdgeInsets.all(5),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(color: c.outline, height: 1, indent: 48, endIndent: 8),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _categoryRow(
    ColorScheme c,
    Color muted,
    _LegendItem item,
    bool ready,
  ) {
    final active = selected == item.label;
    final count = counts[item.label];
    final countText = count == null || (!ready && count == 0) ? '—' : '$count';
    final foreground = active ? c.primary : c.onSurface;
    return Semantics(
      selected: active,
      button: onSelect != null,
      child: Material(
        color: active ? c.primary.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onSelect == null ? null : () => onSelect!(item.label),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 33,
                  height: 33,
                  child: Image.asset(
                    'assets/icons/${item.asset}.png',
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        Icon(item.fallback, color: foreground, size: 24),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.label,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 28),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: c.primary.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    countText,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: c.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Icon(
                  active
                      ? Icons.visibility_outlined
                      : Icons.chevron_right_rounded,
                  color: active ? c.primary : muted,
                  size: 17,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _keyRow(
    ColorScheme c,
    Color muted,
    Widget symbol,
    String title,
    String subtitle,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Row(
        children: [
          SizedBox(width: 34, height: 34, child: Center(child: symbol)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: c.onSurface,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(color: muted, fontSize: 12, height: 1.25),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cluster(Color color) => Container(
    width: 27,
    height: 27,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 2),
    ),
    child: const Text(
      '3',
      style: TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.bold,
        fontSize: 12,
      ),
    ),
  );

  Widget _line(Color color) => Container(
    width: 30,
    height: 6,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
    ),
  );

  Widget _note(Color muted, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(3, 9, 3, 0),
    child: Text(
      text,
      style: TextStyle(color: muted, fontSize: 11, height: 1.4),
    ),
  );
}

class _LegendItem {
  final String label;
  final String asset;
  final IconData fallback;
  const _LegendItem(this.label, this.asset, this.fallback);
}
