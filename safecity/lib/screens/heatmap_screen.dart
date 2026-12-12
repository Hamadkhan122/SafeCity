import 'package:flutter/material.dart';

import 'map_screen.dart';

/// Compatibility entry for callers outside the Home tabs.
/// The Heatmap now uses the same map implementation as Live Map.
class HeatmapScreen extends StatelessWidget {
  const HeatmapScreen({super.key});

  @override
  Widget build(BuildContext context) => const MapScreen(heatmapRequest: 1);
}
