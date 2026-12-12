// SafeCity UI phase 2 badge
import 'package:flutter/material.dart';
import '../services/notification_service.dart';
import '../screens/notification_screen.dart';

class NotificationBadge extends StatefulWidget {
  final NotificationService notificationService;
  const NotificationBadge({super.key, required this.notificationService});
  @override
  State<NotificationBadge> createState() => _NotificationBadgeState();
}

class _NotificationBadgeState extends State<NotificationBadge> {
  late Stream<int> _stream;
  @override
  void initState() {
    super.initState();
    _stream = widget.notificationService.unreadCountStream();
  }

  @override
  void didUpdateWidget(covariant NotificationBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notificationService != widget.notificationService) {
      _stream = widget.notificationService.unreadCountStream();
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<int>(
    stream: _stream,
    builder: (context, snap) {
      final count = snap.data ?? 0;
      final error = snap.hasError;
      return Semantics(
        button: true,
        label: error
            ? 'Notifications, count unavailable'
            : 'Notifications, $count unread',
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const NotificationScreen())),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(
                  Icons.notifications_none,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
              if (count > 0 || error)
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    constraints: const BoxConstraints(
                      minWidth: 19,
                      minHeight: 19,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: error
                          ? const Color(0xFFB45309)
                          : const Color(0xFFDC2626),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.surface,
                      ),
                    ),
                    child: Text(
                      error
                          ? '!'
                          : count > 99
                          ? '99+'
                          : '$count',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 10,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
