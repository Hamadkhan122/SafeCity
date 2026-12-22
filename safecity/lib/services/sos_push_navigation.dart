import 'evaluation_firebase.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../screens/sos_chat_screen.dart';
import 'accident_detection_service.dart';
import 'sos_contact_permission_service.dart';

class SosPushNavigation with WidgetsBindingObserver {
  SosPushNavigation._();

  static final _instance = SosPushNavigation._();

  static const _enabled = bool.fromEnvironment('SAFECITY_PUSH');

  static bool get _supported =>
      _enabled && !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool _started = false;
  static bool _opening = false;
  static String? _readyUid;
  static RemoteMessage? _pending;

  static void init() {
    if (!_supported || _started) return;

    _started = true;
    WidgetsBinding.instance.addObserver(_instance);

    FirebaseMessaging.onMessageOpenedApp.listen(_receive);
    FirebaseMessaging.onMessage.listen(
      _showForegroundNotice,
      onError: (Object error) => debugPrint(
        'SafeCity push: foreground listener unavailable (${error.runtimeType})',
      ),
    );

    FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges().listen((user) {
      if (user == null || user.uid != _readyUid) {
        _readyUid = null;
      }

      if (user == null ||
          (_pending != null && _pending!.data['recipientUid'] != user.uid)) {
        _pending = null;
      }
    });

    unawaited(_initialMessage());
  }

  static Future<void> _initialMessage() async {
    try {
      final message = await FirebaseMessaging.instance.getInitialMessage();

      if (message != null) {
        _receive(message);
      }
    } catch (_) {
      debugPrint('SafeCity: initial notification unavailable');
    }
  }

  static void homeReady() {
    if (!_supported) return;

    _readyUid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    unawaited(_openPending());
  }

  // Foreground FCM notification messages are not visibly presented by
  // default. Display a generic in-app notice, never private payload text.
  static void _showForegroundNotice(RemoteMessage message) {
    if (message.data['kind'] != 'sos_chat') return;
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    final recipient = message.data['recipientUid'];
    final chatId = message.data['chatId'];
    if (uid == null ||
        recipient != uid ||
        chatId is! String ||
        !SosContactPermissionService.validUid(chatId)) {
      return;
    }
    debugPrint('SafeCity push: foreground chat received');
    if (_readyUid != uid ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final navigator = AccidentDetectionService.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(navigator.context);
    if (messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: const Text('New SafeCity emergency chat notification'),
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Open',
          // Existing _receive/_openPending performs server membership and
          // consent verification before opening the chat.
          onPressed: () {
            if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == uid) {
              _receive(message);
            }
          },
        ),
      ),
    );
  }

  static void _receive(RemoteMessage message) {
    if (message.data['kind'] != 'sos_chat') return;

    final recipient = message.data['recipientUid'];
    final chatId = message.data['chatId'];

    if (recipient is! String ||
        chatId is! String ||
        !SosContactPermissionService.validUid(recipient) ||
        !SosContactPermissionService.validUid(chatId)) {
      return;
    }

    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;

    if (uid != null && uid != recipient) return;

    _pending = message;
    unawaited(_openPending());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_openPending());
    }
  }

  static Future<void> _openPending() async {
    final message = _pending;
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;

    if (!_supported ||
        _opening ||
        message == null ||
        uid == null ||
        _readyUid != uid ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }

    if (message.data['recipientUid'] != uid) {
      _pending = null;
      return;
    }

    final chatId = message.data['chatId']!;

    _pending = null;
    _opening = true;

    try {
      final snapshot = await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
          .collection(EvaluationFirebase.collectionPath('sos_chats_v2'))
          .doc(chatId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 8));

      final data = snapshot.data();

      if (data == null) return;

      final owner = data['ownerId'];
      final contact = data['contactUid'];
      final participants = data['participants'];

      if (owner is! String ||
          contact is! String ||
          owner == contact ||
          participants is! List ||
          participants.length != 2 ||
          participants[0] != owner ||
          participants[1] != contact ||
          !participants.contains(uid)) {
        return;
      }

      final approved = await SosContactPermissionService.isApproved(
        recipientUid: contact,
        ownerUid: owner,
        phoneMode: data['contactMode'] == 'phone',
        phone: data['contactPhone'] as String?,
      ).timeout(const Duration(seconds: 5));

      if (!approved ||
          FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid ||
          _readyUid != uid ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }

      final navigator = AccidentDetectionService.navigatorKey.currentState;

      if (navigator == null || !navigator.mounted) return;

      await navigator.push<void>(
        MaterialPageRoute<void>(builder: (_) => SosChatScreen(chatId: chatId)),
      );
    } catch (_) {
      debugPrint('SafeCity: notification chat unavailable');
    } finally {
      _opening = false;
    }
  }
}
