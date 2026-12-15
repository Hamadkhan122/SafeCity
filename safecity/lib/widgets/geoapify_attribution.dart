import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/geoapify_places.dart';

class GeoapifyAttribution extends StatelessWidget {
  const GeoapifyAttribution({super.key});

  @override
  Widget build(BuildContext context) {
    if (!GeoapifyPlaces.configured) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 4,
      children: [
        _link(context, 'Powered by Geoapify', 'https://www.geoapify.com/'),
        _link(
          context,
          '© OpenStreetMap contributors',
          'https://www.openstreetmap.org/copyright',
        ),
      ],
    );
  }

  Widget _link(BuildContext context, String text, String url) => TextButton(
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 28),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    onPressed: () async {
      try {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      } catch (_) {
        /* Link may be unavailable. */
      }
    },
    child: Text(text, style: const TextStyle(fontSize: 10)),
  );
}
