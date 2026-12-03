import 'package:flutter/material.dart';
import '../models/notification_model.dart';

class NotificationTile extends StatelessWidget {
  final NotificationModel notification;
  final double? distanceMeters;
  final VoidCallback onTap;
  final VoidCallback? onMarkRead;
  const NotificationTile({
    super.key,
    required this.notification,
    required this.distanceMeters,
    required this.onTap,
    this.onMarkRead,
  });

  static Color categoryColor(String category) => switch (category) {
    'Accident' => const Color(0xFFDC2626),
    'Fire' => const Color(0xFFEA580C),
    'Road Damage' => const Color(0xFFB45309),
    'Fight' => const Color(0xFF7C3AED),
    'Harassment' => const Color(0xFFDB2777),
    _ => const Color(0xFF64748B),
  };
  static IconData categoryIcon(String category) => switch (category) {
    'Accident' => Icons.car_crash_outlined,
    'Fire' => Icons.local_fire_department_outlined,
    'Road Damage' => Icons.construction,
    'Fight' => Icons.front_hand_outlined,
    'Harassment' => Icons.person_off_outlined,
    _ => Icons.warning_amber_rounded,
  };
  String? get _distance {
    final d = distanceMeters;
    if (d == null || !d.isFinite || d < 0) return null;
    return d < 1000
        ? '${d.round()} m away'
        : '${(d / 1000).toStringAsFixed(1)} km away';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final n = notification;
    final accent = categoryColor(n.category);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: n.isRead
            ? colors.surface
            : colors.primaryContainer.withValues(alpha: .28),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: n.isRead
                ? colors.outlineVariant
                : colors.primary.withValues(alpha: .35),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    categoryIcon(n.category),
                    color: accent,
                    size: 25,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              n.category.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 10,
                                letterSpacing: .7,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (!n.isRead)
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: colors.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        n.title,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (n.message.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          n.message,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ],
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 12,
                        runSpacing: 5,
                        children: [
                          Text(
                            n.timeLabel(),
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 11,
                            ),
                          ),
                          if (_distance != null)
                            Text(
                              _distance!,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                          if (!n.hasLocation)
                            Text(
                              'Location unavailable',
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        n.hasLocation ? 'View on map' : 'View alert',
                        style: TextStyle(
                          color: colors.primary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!n.isRead && onMarkRead != null)
                  IconButton(
                    tooltip: 'Mark as read',
                    onPressed: onMarkRead,
                    icon: Icon(Icons.done, color: colors.primary),
                    visualDensity: VisualDensity.compact,
                  )
                else
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
