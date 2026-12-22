import 'report_evidence_source.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/incident_model.dart';
import 'incident_status_service.dart';
import 'safety_score_service.dart';
import 'performance_service.dart';

/// Screen-local live snapshot. Do not confuse missing data with zero reports.
class SafetyEvidenceFeed extends ChangeNotifier {
  SafetyEvidenceFeed({this.samplePreview = false});
  final bool samplePreview;
  StreamSubscription<ReportEvidenceBatch>? _reportsSub;
  StreamSubscription<Map<String, IncidentVotes>?>? _votesSub;
  Timer? _timer;
  Timer? _initialDeadline;
  List<IncidentModel> _raw = const [];
  List<IncidentModel> incidents = const [];
  Map<String, IncidentVotes>? _votes;
  bool reportsReady = false;
  bool loading = true;
  bool _disposed = false;
  String? reportsMessage;
  int _generation = 0;
  DateTime now = DateTime.now();

  bool get clearanceAvailable => _votes != null;
  bool get estimated => !clearanceAvailable;
  bool clearanceLoading = false;
  String? clearanceMessage;
  Timer? _clearanceDeadline;
  int _clearanceRun = 0;

  Completer<void>? _heatmapLoad;
  void _beginHeatmapLoad() {
    if (!PerformanceService.ready ||
        !PerformanceService.enabled.value ||
        PerformanceService.busy.value) {
      return;
    }

    final completion = Completer<void>();
    _heatmapLoad = completion;

    final result = completion.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {},
    );

    unawaited(
      PerformanceService.measure<void>(
        PerformanceOperation.heatmapLoading,
        () => result,
      ),
    );
  }

  void _finishHeatmapLoad() {
    final completion = _heatmapLoad;
    _heatmapLoad = null;

    if (completion != null && !completion.isCompleted) {
      completion.complete();
    }
  }

  void start({bool monitorHeatmap = false}) {
    if (_disposed) return;

    _finishHeatmapLoad();

    if (monitorHeatmap) {
      _beginHeatmapLoad();
    }
    final generation = ++_generation;
    _reportsSub?.cancel();
    _votesSub?.cancel();
    _clearanceDeadline?.cancel();
    _clearanceRun++;
    _timer?.cancel();
    _initialDeadline?.cancel();
    reportsReady = false;
    loading = true;
    reportsMessage = null;
    _raw = const [];
    _votes = null;
    clearanceLoading = true;
    clearanceMessage = null;
    _publish();
    _initialDeadline = Timer(const Duration(seconds: 15), () {
      if (_disposed || generation != _generation || !loading) return;
      loading = false;
      reportsMessage =
          "No confirmed report data yet. Check your connection and retry.";
      _publish();
    });
    _reportsSub = ReportEvidenceSource.watch(combinedPreview: samplePreview)
        .listen(
          (batch) {
            if (_disposed || generation != _generation) return;
            _initialDeadline?.cancel();
            reportsReady = batch.confirmed;
            loading = false;
            reportsMessage = reportsReady
                ? null
                : batch.message ??
                    'Waiting for confirmed report data. Check your connection.';
            _raw = reportsReady
                ? batch.docs.map((doc) =>
                    ReportEvidenceSource.modelFor(doc, combinedPreview: samplePreview))
                      .whereType<IncidentModel>()
                      .where(
                        (i) =>
                            !i.isTest &&
                            SafetyScoreService.isSupportedCategory(
                              i.category,
                            ) &&
                            SafetyScoreService.isPublicStatus(i.status),
                      )
                      .toList()
                : const [];
            _publish();
          },
          onError: (Object error) {
            if (_disposed || generation != _generation) return;
            _initialDeadline?.cancel();
            reportsReady = false;
            loading = false;
            _raw = const [];
            reportsMessage =
                'Report data unavailable. Check connection or Firebase access.';
            debugPrint('Safety reports stream: ${error.runtimeType}');
            _publish();
          },
        );
    retryClearance();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_disposed && generation == _generation) _publish();
    });
  }

  /// Retry votes independently: keep the confirmed report feed intact.
  void retryClearance() {
    if (_disposed) return;
    final run = ++_clearanceRun;
    _votesSub?.cancel();
    _clearanceDeadline?.cancel();
    _votes = null;
    clearanceLoading = true;
    clearanceMessage = null;
    _publish();
    _clearanceDeadline = Timer(const Duration(seconds: 15), () {
      if (_disposed || run != _clearanceRun || clearanceAvailable) return;
      clearanceLoading = false;
      clearanceMessage =
          'No confirmed clearance data yet. Retry or check connection.';
      _publish();
    });
    _votesSub = IncidentStatusService.watchConfirmedVotes(samplePreview: samplePreview).listen(
      (votes) {
        if (_disposed || run != _clearanceRun) return;
        _votes = votes;
        if (votes != null) {
          _clearanceDeadline?.cancel();
          clearanceLoading = false;
          clearanceMessage = null;
        } else if (!clearanceLoading) {
          clearanceMessage = 'Waiting for server-confirmed clearance data.';
        }
        _publish();
      },
      onError: (Object error) {
        if (_disposed || run != _clearanceRun) return;
        _clearanceDeadline?.cancel();
        _votes = null;
        clearanceLoading = false;
        final code = error is FirebaseException
            ? error.code
            : error.runtimeType.toString();
        clearanceMessage = code == 'permission-denied'
            ? 'Clearance access denied. Check Firebase permissions.'
            : 'Clearance unavailable. Check connection and retry.';
        debugPrint('Safety clearance stream: $code');
        _publish();
      },
    );
  }

  void _publish() {
    now = DateTime.now();
    final votes = _votes;
    // Match the dashboard's conservative report-only fallback when votes fail.
    final source = votes == null
        ? _raw
        : IncidentStatusService.applyStatus(_raw, votes);
    incidents = List.unmodifiable(
      source.where((i) => SafetyScoreService.timeFactor(i.createdAt, now) > 0),
    );
    if (!loading) {
      _finishHeatmapLoad();
    }

    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _finishHeatmapLoad();
    _reportsSub?.cancel();
    _votesSub?.cancel();
    _clearanceDeadline?.cancel();
    _clearanceRun++;
    _timer?.cancel();
    _initialDeadline?.cancel();
    super.dispose();
  }
}
