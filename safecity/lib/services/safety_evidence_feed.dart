import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../models/incident_model.dart';
import 'incident_status_service.dart';
import 'safety_score_service.dart';
import 'performance_service.dart';

/// Screen-local live snapshot. Do not confuse missing data with zero reports.
class SafetyEvidenceFeed extends ChangeNotifier {
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _reportsSub;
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
    _timer?.cancel();
    _initialDeadline?.cancel();
    reportsReady = false;
    loading = true;
    reportsMessage = null;
    _raw = const [];
    _votes = null;
    _publish();
    _initialDeadline = Timer(const Duration(seconds: 15), () {
      if (_disposed || generation != _generation || !loading) return;
      loading = false;
      reportsMessage =
          "No confirmed report data yet. Check your connection and retry.";
      _publish();
    });
    _reportsSub = FirebaseFirestore.instance
        .collection('reports')
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snap) {
            if (_disposed || generation != _generation) return;
            _initialDeadline?.cancel();
            reportsReady =
                !snap.metadata.isFromCache && !snap.metadata.hasPendingWrites;
            loading = false;
            reportsMessage = reportsReady
                ? null
                : 'Waiting for confirmed report data. Check your connection.';
            _raw = reportsReady
                ? IncidentModel.listFromDocs(snap.docs)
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
    _votesSub = IncidentStatusService.watchConfirmedVotes().listen(
      (votes) {
        if (_disposed || generation != _generation) return;
        _votes = votes;
        _publish();
      },
      onError: (Object error) {
        if (_disposed || generation != _generation) return;
        _votes = null;
        debugPrint('Safety clearance stream: ${error.runtimeType}');
        _publish();
      },
    );
    _timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!_disposed && generation == _generation) _publish();
    });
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
  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _finishHeatmapLoad();
    _reportsSub?.cancel();
    _votesSub?.cancel();
    _timer?.cancel();
    _initialDeadline?.cancel();
    super.dispose();
  }
}
