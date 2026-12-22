import 'package:flutter/material.dart';

import '../models/incident_model.dart';
import '../services/safety_evidence_feed.dart';
import '../services/safety_score_service.dart';
import '../services/sample_incident_data.dart';
import 'map_screen.dart';
import 'safetyscore_screen.dart';

/// A read-only workspace in the FYP build. Never replaces the live Home
/// score, regular incident history, navigation, reports, or emergency features.
class CombinedDemoScreen extends StatelessWidget {
  const CombinedDemoScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Combined demo')),
    body: const SafeArea(child: CombinedDemoPanel()),
  );
}

/// The compact version is also placed on Home so the combined score is
/// visible alongside (not confused with) the actual live safety score.
class CombinedDemoPanel extends StatefulWidget {
  const CombinedDemoPanel({super.key, this.compact = false});
  final bool compact;

  @override
  State<CombinedDemoPanel> createState() => _CombinedDemoPanelState();
}

class _CombinedDemoPanelState extends State<CombinedDemoPanel> {
  late final SafetyEvidenceFeed _feed;

  @override
  void initState() {
    super.initState();
    _feed = SafetyEvidenceFeed(samplePreview: true);
    if (SampleIncidentData.combinedPreviewEnabled) _feed.start();
  }

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  void _open(Widget screen) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => screen));
  }

  Widget _summary(List<IncidentModel> records, SafetyResult? result) {
    final theme = Theme.of(context);
    final live = records.where((record) => !record.isDemo).length;
    final sample = records.length - live;
    final nearby = records.where((i) => SafetyScoreService.distanceMeters(
      SampleIncidentData.latitude,
      SampleIncidentData.longitude,
      i.latitude,
      i.longitude,
    ) <= SafetyScoreService.defaultRadiusMeters);
    final nearbyLive = nearby.where((i) => !i.isDemo).length;
    final nearbySample = nearby.where((i) => i.isDemo).length;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Combined demo safety score', style: theme.textTheme.titleLarge),
            const SizedBox(height: 5),
            Text('DEMO · not live safety or travel',
                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.error)),
            const SizedBox(height: 8),
            const Text('COMSATS area, Abbottabad · 1 km radius'),
            const SizedBox(height: 12),
            if (result == null) ...[
              Text(_feed.reportsMessage ?? 'Waiting for both datasets...'),
              TextButton(onPressed: _feed.start, child: const Text('Retry data')),
            ] else ...[
              Text('${result.score}/100', style: theme.textTheme.displaySmall),
              if (_feed.estimated)
                Text(_feed.clearanceMessage ?? 'Clearance pending · provisional estimate'),
              Text('$nearbyLive real + $nearbySample sample reports nearby'),
              Text('${result.incidentCount} distinct incidents counted'),
              Text('Eligible reports in feed: $live real + $sample sample'),
              if (_feed.estimated)
                TextButton(onPressed: _feed.retryClearance, child: const Text('Retry clearance')),
            ],
            const SizedBox(height: 6),
            const Text('The combined score is an evaluation of both datasets only.'),
            const SizedBox(height: 4),
            if (widget.compact)
              TextButton.icon(
                onPressed: () => _open(const CombinedDemoScreen()),
                icon: const Icon(Icons.science_outlined),
                label: const Text('Open combined demo'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!SampleIncidentData.combinedPreviewEnabled) {
      return const Center(child: Text('Combined preview is disabled in this build.'));
    }
    return AnimatedBuilder(
      animation: _feed,
      builder: (context, _) {
        final reports = _feed.reportsReady
            ? (_feed.incidents.toList()
                ..sort((a, b) => (b.createdAt ?? DateTime(1970))
                    .compareTo(a.createdAt ?? DateTime(1970))))
            : <IncidentModel>[];
        final score = _feed.reportsReady
            ? SafetyScoreService.scoreAt(
                lat: SampleIncidentData.latitude,
                lng: SampleIncidentData.longitude,
                radiusMeters: SafetyScoreService.defaultRadiusMeters,
                incidents: _feed.incidents,
                now: _feed.now,
              )
            : null;
        if (widget.compact) return _summary(reports, score);
        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: reports.length + 1,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _summary(reports, score),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () => _open(const MapScreen(samplePreview: true)),
                  icon: const Icon(Icons.map_outlined),
                  label: const Text('Combined map & route comparison'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _open(const MapScreen(samplePreview: true, heatmapRequest: 1)),
                  icon: const Icon(Icons.layers_outlined),
                  label: const Text('Combined heatmap'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _open(const SafetyScoreScreen(samplePreview: true)),
                  icon: const Icon(Icons.shield_outlined),
                  label: const Text('Combined area score'),
                ),
                const SizedBox(height: 18),
                Text('Combined incident history',
                    style: Theme.of(context).textTheme.titleLarge),
                const Text('Eligible real and synthetic reports · read-only'),
                const Divider(),
                if (reports.isEmpty && _feed.reportsReady)
                  const Text('No eligible reports in either dataset.'),
              ]);
            }
            final incident = reports[index - 1];
            final date = incident.createdAt?.toLocal();
            final dateText = date == null
                ? 'Date unknown'
                : MaterialLocalizations.of(context).formatShortDate(date);
            final source = incident.isDemo ? 'SAMPLE' : 'REAL';
            return ListTile(
              leading: Icon(incident.isDemo
                  ? Icons.science_outlined
                  : Icons.report_outlined),
              title: Text('$source · ${incident.category}'),
              subtitle: Text([
                incident.address.isEmpty ? 'Location unavailable' : incident.address,
                dateText,
                incident.resolved ? 'Cleared / ended' : incident.status,
              ].join(' · ')),
              isThreeLine: true,
            );
          },
        );
      },
    );
  }
}
