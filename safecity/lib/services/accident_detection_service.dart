// Foreground phone impact detection; no claim of crash diagnosis or
// background/force-closed monitoring.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/sos_screen.dart';
import 'impact_detector.dart';
import 'settings_service.dart';

class AccidentDetectionService {
  AccidentDetectionService._();

  static final navigatorKey = GlobalKey<NavigatorState>();
  static const thresholdsG = ImpactDetector.thresholdsG;
  static final status = ValueNotifier<String>('Not monitoring');
  static final latestG = ValueNotifier<double?>(null);
  static const _accel = EventChannel('safecity/accel');
  static final _detector = ImpactDetector();
  static final _clock = Stopwatch()..start();
  static final _observer = _DetectionLifecycle();
  static StreamSubscription<dynamic>? _sub;
  static Future<void> _transition = Future<void>.value();
  static Timer? _watchdog;
  static Duration? _lastSample;
  static Duration? _lastDisplay;
  static bool _initialized = false;
  static bool _dialogOpen = false;
  static int _epoch = 0;
  static int _testDepth = 0;
  static int _streamGeneration = 0;

  static bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  static String? get _uid => _initialized
      ? FirebaseAuth.instance.currentUser?.uid
      : null;
  static bool get _armed => _initialized && _foreground &&
      _uid != null && AppSettings.accidentDetection.value &&
      !AppSettings.loadFailed.value && _testDepth == 0;
  static bool get _shouldMonitor => _initialized && _foreground &&
      (_armed || _testDepth > 0);

  static void init() {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(_observer);
    AppSettings.accidentDetection.addListener(_invalidateAndSync);
    AppSettings.loadFailed.addListener(_invalidateAndSync);
    AppSettings.sensitivity.addListener(_detector.resetCandidate);
    // Invalidate any countdown if sign-in state changes.
    FirebaseAuth.instance.authStateChanges().listen((_) => _invalidateAndSync());
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  static void _invalidateAndSync() {
    _epoch++;
    _detector.resetCandidate();
    _sync();
  }

  static void _sync() {
    final want = _shouldMonitor;
    if (!want) {
      _streamGeneration++;
      _lastSample = null;
      latestG.value = null;
      status.value = !_initialized
          ? 'Sensor service unavailable in this build'
          : AppSettings.accidentDetection.value
              ? 'Paused · open app and sign in'
              : 'Off';
    }
    // Serialize native stream registration/cancellation, including fast pause
    // and resume or toggling settings while the previous stream is closing.
    _transition = _transition.then((_) async {
      if (!want) {
        _watchdog?.cancel();
        final previous = _sub;
        _sub = null;
        if (previous != null) await previous.cancel();
      } else if (_shouldMonitor && _sub == null) {
        _start();
      }
    }).catchError((Object error) {
      status.value = 'Sensor connection unavailable';
      debugPrint('Sensor transition: ${error.runtimeType}');
    });
  }

  static void _start() {
    final generation = ++_streamGeneration;
    bool current() => generation == _streamGeneration && _shouldMonitor;
    _lastSample = null;
    _lastDisplay = null;
    _detector.resetCandidate();
    status.value = 'Waiting for sensor readings';
    final started = _clock.elapsed;
    _sub = _accel.receiveBroadcastStream().listen(
      (value) {
        if (!current() || value is! num) return;
        final g = value.toDouble() / 9.81;
        if (!g.isFinite || g < 0) {
          _detector.resetCandidate();
          return;
        }
        final now = _clock.elapsed;
        _lastSample = now;
        status.value = _testDepth > 0
            ? 'Sensor test · SOS blocked'
            : 'Monitoring while app is open';
        if (_lastDisplay == null ||
            now - _lastDisplay! >= const Duration(milliseconds: 200)) {
          _lastDisplay = now;
          latestG.value = g;
        }
        if (!_armed || _dialogOpen) {
          _detector.resetCandidate();
          return;
        }
        if (_detector.observe(g, now, AppSettings.sensitivity.value)) {
          unawaited(showCheck());
        }
      },
      onError: (Object error) {
        if (!current()) return;
        status.value = 'Sensor unavailable · no impact monitoring';
        latestG.value = null;
        _detector.resetCandidate();
        debugPrint('Accelerometer error: ${error.runtimeType}');
      },
      onDone: () {
        if (!current()) return;
        status.value = 'Sensor disconnected · reopen app to retry';
        latestG.value = null;
        _detector.resetCandidate();
      },
    );
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!current()) return;
      if (_clock.elapsed - (_lastSample ?? started) >
          const Duration(seconds: 4)) {
        status.value = 'No recent sensor readings · reopen app to retry';
        latestG.value = null;
        _detector.resetCandidate();
      }
    });
  }

  /// Used for both sensor and countdown testing. Absolutely no automatic SOS
  /// can start while the test is open, whether detection was on or off.
  static Future<T> withoutDispatch<T>(Future<T> Function() action) async {
    _testDepth++;
    _invalidateAndSync();
    try {
      return await action();
    } finally {
      _testDepth--;
      _invalidateAndSync();
    }
  }

  static Future<void> showCheck({bool test = false}) async {
    final nav = navigatorKey.currentState;
    final ctx = nav?.overlay?.context;
    if (nav == null || ctx == null || _dialogOpen || (!test && !_armed)) return;
    final owner = _uid;
    final epoch = _epoch;
    bool stillArmed() => !test && _armed && _epoch == epoch && _uid == owner;
    _dialogOpen = true;
    bool? sendSos;
    try {
      Future<bool?> open() => showDialog<bool>(
        context: ctx,
        barrierDismissible: false,
        builder: (_) => _AccidentCountdownDialog(
          seconds: AppSettings.sosCountdown.value,
          test: test,
        ),
      );
      sendSos = await (test ? withoutDispatch(open) : open());
    } catch (error) {
      debugPrint('Accident countdown: ${error.runtimeType}');
    } finally {
      _dialogOpen = false;
    }
    if (sendSos == true && stillArmed() && nav.mounted) {
      nav.push(MaterialPageRoute(
        builder: (_) => SosScreen(
          autoSend: true,
          reason: 'Possible accident detected',
          autoSendAllowed: stillArmed,
        ),
      ));
    }
  }
}

class _DetectionLifecycle extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AccidentDetectionService._invalidateAndSync();
  }
}

class _AccidentCountdownDialog extends StatefulWidget {
  final int seconds;
  final bool test;
  const _AccidentCountdownDialog({required this.seconds, required this.test});

  @override
  State<_AccidentCountdownDialog> createState() =>
      _AccidentCountdownDialogState();
}

class _AccidentCountdownDialogState extends State<_AccidentCountdownDialog> {
  late int _left = widget.seconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_left <= 1) {
        t.cancel();
        Navigator.pop(context, !widget.test);
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Column(
        children: [
          const Icon(Icons.car_crash, color: Color(0xffD32F2F), size: 46),
          const SizedBox(height: 8),
          Text(
            widget.test ? "Test: Accident detected" : "Accident detected?",
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.test
                ? 'Countdown preview only. No emergency contact will be notified.'
                : "A sudden impact was detected. If you don't cancel, SafeCity "
                  "will attempt SOS to your saved emergency contact. Delivery "
                  "depends on permissions, contact settings and connectivity.",
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: 86,
            height: 86,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 86,
                  height: 86,
                  child: CircularProgressIndicator(
                    value: (_left / widget.seconds).clamp(0.0, 1.0).toDouble(),
                    strokeWidth: 7,
                    backgroundColor: Colors.red.shade50,
                    valueColor:
                        const AlwaysStoppedAnimation(Color(0xffD32F2F)),
                  ),
                ),
                Text(
                  "$_left",
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.bold,
                    color: Color(0xffD32F2F),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actionsAlignment: MainAxisAlignment.spaceEvenly,
      actions: [
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.green,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, false),
          child: const Text("I'm OK"),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xffD32F2F),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, !widget.test),
          child: Text(widget.test ? "Finish test" : "Send SOS now"),
        ),
      ],
    );
  }
}
