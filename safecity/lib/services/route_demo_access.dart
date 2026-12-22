import 'evaluation_firebase.dart';
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ValueNotifier, immutable;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

/// In-memory permission state; never persisted as a device preference.
@immutable
class DemoAccessState {
  const DemoAccessState({
    this.uid,
    this.authorized = false,
    this.enabled = false,
    this.checking = false,
  });

  final String? uid;
  final bool authorized;
  final bool enabled;
  final bool checking;

  bool allows(String? currentUid) =>
      currentUid != null && uid == currentUid && authorized && enabled;

  /// Only a boolean custom claim grants permission, not profile fields.
  static bool grants(Map<String, dynamic>? claims) =>
      claims?['demoAccess'] == true;
}

/// Firebase-issued custom claims authorize the local demo tools. No client
/// writes, passwords, hard-coded allowlist or persistent enable flag.
class RouteDemoAccess {
  RouteDemoAccess._();

  static final state = ValueNotifier<DemoAccessState>(const DemoAccessState());
  static FirebaseAuth? _auth;
  static int _generation = 0;
  static Timer? _poll;
  static bool get enabled => state.value.allows(_auth?.currentUser?.uid);

  static void init() {
    if (_auth != null) return;
    final auth = FirebaseAuth.instanceFor(app: EvaluationFirebase.app);
    _auth = auth;
    WidgetsBinding.instance.addObserver(_DemoLifecycle());
    // App-lifetime listener; auth changes always start a new OFF session.
    auth.authStateChanges().listen(
      (user) {
        _generation++;
        _publish(DemoAccessState(uid: user?.uid));
        if (user != null) unawaited(_verify());
      },
      onError: (Object _) {
        _generation++;
        _publish(const DemoAccessState());
      },
    );
  }

  static void _publish(DemoAccessState value) {
    state.value = value;
    if (value.enabled) {
      _poll ??= Timer.periodic(const Duration(minutes: 1), (_) {
        if (!state.value.checking) unawaited(_verify());
      });
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  static Future<bool> setEnabled(bool value) async {
    if (!value) {
      _generation++; // discard any pending enable or verification
      final current = state.value;
      _publish(
        DemoAccessState(
          uid: current.uid,
          authorized:
              current.authorized && current.uid == _auth?.currentUser?.uid,
        ),
      );
      return true;
    }
    if (!state.value.authorized || state.value.checking) return false;
    return _verify(enable: true);
  }

  static Future<bool> _verify({bool enable = false}) async {
    final user = _auth?.currentUser;
    if (user == null) {
      _generation++;
      _publish(const DemoAccessState());
      return false;
    }
    final generation = ++_generation;
    final previous = state.value;
    final same = previous.uid == user.uid;
    _publish(
      DemoAccessState(
        uid: user.uid,
        authorized: same && previous.authorized,
        enabled: same && previous.enabled,
        checking: true,
      ),
    );
    bool current() =>
        generation == _generation && _auth?.currentUser?.uid == user.uid;
    try {
      final result = await user
          .getIdTokenResult(true)
          .timeout(const Duration(seconds: 10));
      if (!current()) return false;
      final allowed = DemoAccessState.grants(result.claims);
      _publish(
        DemoAccessState(
          uid: user.uid,
          authorized: allowed,
          enabled: allowed && (enable || (same && previous.enabled)),
        ),
      );
      return allowed;
    } catch (_) {
      if (current()) _publish(DemoAccessState(uid: user.uid));
      return false;
    }
  }

  static void onResume() {
    if (state.value.authorized && !state.value.checking) {
      unawaited(_verify());
    }
  }
}

class _DemoLifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) RouteDemoAccess.onResume();
  }
}
