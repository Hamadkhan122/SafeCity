import 'evaluation_firebase.dart';
import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Android beta candidate. Enable only after the V2 rules are deployed.
class SosPushService with WidgetsBindingObserver {
  SosPushService._();
  static final _instance = SosPushService._();
  static const _enabled = !EvaluationFirebase.enabled && bool.fromEnvironment('SAFECITY_PUSH');
  static bool get _supported =>
      _enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static const _base = 'https://safecity-notifications.rf7901219.workers.dev';
  static final _auth = FirebaseAuth.instanceFor(app: EvaluationFirebase.app);
  static final _fcm = FirebaseMessaging.instance;
  static Future<void> _queue = Future<void>.value();
  static bool _started = false;
  static bool _loggingOut = false;
  static bool _foreground = true;
  static bool _asked = false;
  static String? _pendingUid, _pendingToken, _registeredUid, _registeredToken;
  static DateTime? _attemptedAt, _registeredAt;
  static String? _pendingChallengeId;

  static void _enqueue(Future<void> Function() task) {
    _queue = _queue.then((_) => task()).catchError((Object error) {
      debugPrint(
        'SafeCity push: operation not confirmed (${error.runtimeType})',
      );
    });
  }

  static Future<Map<String, dynamic>> _post(
    User user,
    String path,
    Map<String, String> body,
  ) async {
    final jwt = await user.getIdToken().timeout(const Duration(seconds: 8));
    if (jwt == null || _auth.currentUser?.uid != user.uid) {
      throw StateError('Account unavailable');
    }
    final response = await http
        .post(
          Uri.parse('$_base$path'),
          headers: {
            'Authorization': 'Bearer $jwt',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));
    // Log only the fixed endpoint path and numeric status, never payloads.
    debugPrint('SafeCity push: $path HTTP ${response.statusCode}');
    final data = jsonDecode(response.body);
    if (response.statusCode != 200 ||
        data is! Map ||
        data['status'] is! String) {
      // Never print device tokens, ID tokens, proofs or response bodies.
      throw StateError('Push endpoint not accepted (${response.statusCode})');
    }
    return Map<String, dynamic>.from(data);
  }

  static void init() {
    if (!_supported || _started) return;
    _started = true;
    debugPrint('SafeCity push: initialized');
    WidgetsBinding.instance.addObserver(_instance);
    FirebaseMessaging.onMessage.listen((message) {
      if (message.data['kind'] == 'device_challenge') {
        debugPrint('SafeCity push: device challenge received');
        _enqueue(() => _confirm(message));
      }
    }, onError: (Object _) => debugPrint('SafeCity push: receive unavailable'));
    _fcm.onTokenRefresh.listen(
      (_) => _enqueue(_register),
      onError: (Object _) => debugPrint('SafeCity push: token unavailable'),
    );
    _auth.authStateChanges().listen(
      (_) => _enqueue(_register),
      onError: (Object _) => debugPrint('SafeCity push: auth unavailable'),
    );
    Timer.periodic(const Duration(minutes: 3), (_) {
      if (_foreground) _enqueue(_register);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _enqueue(_register);
  }

  static Future<void> _register() async {
    if (_loggingOut || !_foreground) return;
    final user = _auth.currentUser;
    if (user == null) return;
    final uid = user.uid;
    var settings = await _fcm.getNotificationSettings().timeout(
      const Duration(seconds: 8),
    );
    if (!_asked &&
        settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      _asked = true;
      settings = await _fcm.requestPermission().timeout(
        const Duration(seconds: 45),
      );
    }
    if (_loggingOut ||
        _auth.currentUser?.uid != uid ||
        (settings.authorizationStatus != AuthorizationStatus.authorized &&
            settings.authorizationStatus != AuthorizationStatus.provisional)) {
      if (!_loggingOut && _auth.currentUser?.uid == uid) {
        debugPrint('SafeCity push: notification permission unavailable');
      }
      return;
    }
    // Invalidate the previously shared smoke-test token on first enabled run.
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('safecity.push.token_reset.v2') != true) {
      await _fcm.setAutoInitEnabled(false).timeout(const Duration(seconds: 8));
      await _fcm.deleteToken().timeout(const Duration(seconds: 8));
      if (!await prefs.setBool('safecity.push.token_reset.v2', true)) {
        throw StateError('Token reset not recorded');
      }
    }
    if (_loggingOut || _auth.currentUser?.uid != uid) return;
    await _fcm.setAutoInitEnabled(true).timeout(const Duration(seconds: 8));
    final token = await _fcm.getToken().timeout(const Duration(seconds: 8));
    if (token == null || _loggingOut || _auth.currentUser?.uid != uid) return;
    if (_registeredUid == uid &&
        _registeredToken == token &&
        _registeredAt != null &&
        DateTime.now().difference(_registeredAt!) < const Duration(hours: 24)) {
      return;
    }
    if (_pendingUid == uid &&
        _pendingToken == token &&
        _attemptedAt != null &&
        DateTime.now().difference(_attemptedAt!) < const Duration(minutes: 3)) {
      return;
    }
    if (_registeredUid == uid &&
        _registeredToken != null &&
        _registeredToken != token) {
      try {
        await _post(user, '/device/unregister', {'token': _registeredToken!});
      } catch (_) {
        debugPrint('SafeCity push: old registration cleanup not confirmed');
      }
    }
    _pendingUid = uid;
    _pendingToken = token;
    _attemptedAt = DateTime.now();
    _pendingChallengeId = null;
    final response = await _post(user, '/device/challenge', {'token': token});
    final challengeId = response['challengeId'];
    if (response['status'] != 'challenge_sent' || challengeId is! String) {
      throw StateError('Challenge not confirmed');
    }
    _pendingChallengeId = challengeId;
    debugPrint('SafeCity push: challenge_sent');
  }

  static Future<void> _confirm(RemoteMessage message) async {
    final user = _auth.currentUser;
    final data = message.data;
    final id = data['challengeId'], proof = data['proof'];
    if (_loggingOut ||
        user == null ||
        user.uid != _pendingUid ||
        data['recipientUid'] != user.uid ||
        id is! String ||
        id != _pendingChallengeId ||
        proof is! String ||
        _pendingToken == null) {
      return;
    }
    final token = await _fcm.getToken().timeout(const Duration(seconds: 8));
    if (token == null ||
        token != _pendingToken ||
        _loggingOut ||
        _auth.currentUser?.uid != user.uid) {
      return;
    }
    final status = await _post(user, '/device/confirm', {
      'challengeId': id,
      'proof': proof,
    });
    if (status['status'] == 'registered' &&
        _auth.currentUser?.uid == user.uid) {
      _registeredUid = user.uid;
      _registeredToken = token;
      _registeredAt = DateTime.now();
      _pendingChallengeId = null;
      debugPrint('SafeCity push: registered');
    }
  }

  /// Firestore writes remain successful even when push fails.
  static Future<void> notifyMessage(
    String uid,
    String chatId,
    String messageId, {
    bool connect = false,
  }) async {
    if (!_supported || _loggingOut) return;
    final user = _auth.currentUser;
    if (user == null || user.uid != uid) return;
    try {
      final status = await _post(
        user,
        connect ? '/connect/notify' : '/notify',
        {'chatId': chatId, 'messageId': messageId},
      );
      final result = status['status'];
      const safeStatuses = {
        'sent',
        'queued',
        'delivered',
        'accepted',
        'ok',
        'duplicate',
        'already_sent',
        'no_devices',
        'no_device',
        'no_tokens',
        'no_recipient',
        'skipped',
        'not_registered',
        'failed',
        'partial',
      };
      debugPrint(
        'SafeCity push: notify result ${safeStatuses.contains(result) ? result : "unrecognized_status"}',
      );
    } catch (error) {
      debugPrint(
        'SafeCity push: notification not confirmed (${error.runtimeType})',
      );
    }
  }

  static Future<void> signOut() async {
    if (!_supported) {
      await _auth.signOut();
      return;
    }
    if (_loggingOut) throw StateError('Sign out already in progress');
    _loggingOut = true;
    try {
      await _queue;
      final user = _auth.currentUser;
      if (user != null) {
        final tokens = <String>{
          if (_registeredUid == user.uid && _registeredToken != null)
            _registeredToken!,
          if (_pendingUid == user.uid && _pendingToken != null) _pendingToken!,
        };
        try {
          final token = await _fcm.getToken().timeout(
            const Duration(seconds: 5),
          );
          if (token != null) tokens.add(token);
        } catch (_) {
          debugPrint('SafeCity push: token unavailable during logout');
        }
        for (final token in tokens) {
          try {
            await _post(user, '/device/unregister', {'token': token});
          } catch (_) {
            debugPrint('SafeCity push: unregister not confirmed');
          }
        }
      }
      try {
        await _fcm
            .setAutoInitEnabled(false)
            .timeout(const Duration(seconds: 5));
        await _fcm.deleteToken().timeout(const Duration(seconds: 5));
      } catch (_) {
        debugPrint('SafeCity push: local token cleanup not confirmed');
      }
      _pendingUid = _pendingToken = _registeredUid = _registeredToken = null;
      _attemptedAt = _registeredAt = null;
      _pendingChallengeId = null;
      await _auth.signOut();
    } finally {
      _loggingOut = false;
    }
  }
}
