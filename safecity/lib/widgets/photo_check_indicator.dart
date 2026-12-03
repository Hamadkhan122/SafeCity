import 'package:flutter/material.dart';

import '../services/aive_service.dart';

const _red = Color(0xffE53935);
const _yellow = Color(0xffFDD835);
const _green = Color(0xff43A047);

/// Preliminary photo check only. The final report still goes through AIVE.
class PhotoCheckIndicator extends StatelessWidget {
  final bool checking;
  final PhotoVerdict? verdict;
  final bool unavailable;

  const PhotoCheckIndicator({
    super.key,
    required this.checking,
    this.verdict,
    this.unavailable = false,
  });

  // Retained for existing callers.
  static Color colorFor(double v) {
    final x = v.clamp(0.0, 1.0);
    return x < 0.5
        ? Color.lerp(_red, _yellow, x / 0.5)!
        : Color.lerp(_yellow, _green, (x - 0.5) / 0.5)!;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final v = verdict;
    final Color accent;
    final Color background;
    final IconData icon;
    final String title;
    final String subtitle;
    if (checking) {
      accent = dark ? const Color(0xff93C5FD) : const Color(0xff1D4ED8);
      background = dark ? const Color(0xff172C4B) : const Color(0xffEFF6FF);
      icon = Icons.auto_awesome;
      title = 'Checking photo evidence';
      subtitle = 'AI is checking the scene and incident category.';
    } else if (unavailable || v == null) {
      accent = dark ? const Color(0xffFCD34D) : const Color(0xff92400E);
      background = dark ? const Color(0xff30291B) : const Color(0xffFFFBEB);
      icon = Icons.help_outline;
      title = 'Photo check unavailable';
      subtitle = 'Retry the photo check or capture a new photo.';
    } else if (v.passed) {
      accent = dark ? const Color(0xff6EE7B7) : const Color(0xff047857);
      background = dark ? const Color(0xff12352F) : const Color(0xffECFDF5);
      icon = Icons.check_circle_outline;
      title = 'Photo check passed';
      subtitle = v.message;
    } else {
      accent = dark ? const Color(0xffFCA5A5) : const Color(0xffB91C1C);
      background = dark ? const Color(0xff38202A) : const Color(0xffFEF2F2);
      icon = Icons.error_outline;
      title = 'Photo rejected';
      subtitle = v.message;
    }
    final muted = dark ? const Color(0xffC7D7EC) : const Color(0xff475569);
    return Semantics(
      liveRegion: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: accent.withValues(alpha: .30)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .10),
                borderRadius: BorderRadius.circular(12),
              ),
              alignment: Alignment.center,
              child: checking
                  ? SizedBox.square(
                      dimension: 23,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: accent,
                      ),
                    )
                  : Icon(icon, color: accent, size: 25),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: accent,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: TextStyle(color: muted, fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
