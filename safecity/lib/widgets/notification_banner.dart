import 'dart:async';
import 'package:flutter/material.dart';
import '../models/notification_model.dart';
import 'notification_tile.dart';

class NotificationBanner extends StatefulWidget {
  final NotificationModel notification;
  final VoidCallback onView;
  final VoidCallback onDismiss;
  const NotificationBanner({
    super.key,
    required this.notification,
    required this.onView,
    required this.onDismiss,
  });
  @override
  State<NotificationBanner> createState() => _NotificationBannerState();
}

class _NotificationBannerState extends State<NotificationBanner> {
  Timer? _timer;
  void _restart() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 6), () {
      if (mounted) widget.onDismiss();
    });
  }

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didUpdateWidget(covariant NotificationBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notification.id != widget.notification.id) _restart();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.notification;
    final accent = NotificationTile.categoryColor(n.category);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Material(
        color: const Color(0xFF10254C),
        elevation: 8,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: .22),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  NotificationTile.categoryIcon(n.category),
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'NEW INCIDENT ALERT',
                      style: TextStyle(
                        color: Color(0xFFB9CBE7),
                        letterSpacing: .8,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      n.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      n.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFD7E3F5),
                        fontSize: 12,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        _timer?.cancel();
                        widget.onView();
                      },
                      child: const Text(
                        'Open alerts',
                        style: TextStyle(
                          color: Color(0xFFBBD6FF),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Dismiss alert',
                onPressed: () {
                  _timer?.cancel();
                  widget.onDismiss();
                },
                icon: const Icon(Icons.close, color: Colors.white70),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
