import 'evaluation_firebase.dart';
import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'settings_service.dart';
import 'sos_policy.dart';

class SmsService {
  SmsService._();
  static const _channel = MethodChannel('safecity/sms');
  static const Duration updateEvery = Duration(minutes: 5);
  static const int maxUpdates = 6;
  static Timer? _timer;
  static StreamSubscription<User?>? _authSub;
  static StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _chatSub;
  static String? _trackingChatId, _trackingPhone, _owner;
  static String _trackingName = 'Your contact';
  static int _sent = 0, _generation = 0;
  static bool _busy = false;

  static String mapsLink(double lat, double lng) =>
      'https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}';

  /// Native acknowledgement is not a delivery receipt.
  static Future<bool> send(String number, String text) async {
    if (EvaluationFirebase.enabled) return false;
    if (number.trim().isEmpty || text.trim().isEmpty) return false;
    try {
      return await _channel.invokeMethod<bool>('sendSms', {
            'number': number.replaceAll(RegExp(r'[^0-9+]'), ''),
            'text': text,
          }) ==
          true;
    } catch (_) {
      return false;
    }
  }

  static String sosText(String name, String reason, double lat, double lng) =>
      'EMERGENCY! $name needs help: $reason. Current location: ${mapsLink(lat, lng)}. Please call now. - SafeCity';
  static String sosWithoutLocation(String name, String reason) =>
      'EMERGENCY! $name needs help: $reason. GPS location unavailable. Please call now. - SafeCity';

  static void _sharingChanged() {
    if (!SosPolicy.sharingAllowed) stopLocationUpdates();
  }

  static bool _valid(int generation) =>
      generation == _generation &&
      SosPolicy.sharingAllowed &&
      _owner != null &&
      FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == _owner &&
      _trackingChatId != null;

  static void startLocationUpdates({
    required String chatId,
    required String phone,
    required String name,
  }) {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (!SosPolicy.sharingAllowed || uid == null || phone.trim().isEmpty) {
      return;
    }
    if (_trackingChatId == chatId &&
        _trackingPhone == phone &&
        _owner == uid &&
        _timer != null) {
      return;
    }
    stopLocationUpdates();
    _trackingChatId = chatId;
    _trackingPhone = phone;
    _trackingName = name;
    _owner = uid;
    _sent = 0;
    final generation = _generation;
    AppSettings.liveLocationSharing.addListener(_sharingChanged);
    AppSettings.loadFailed.addListener(_sharingChanged);
    _authSub = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges().listen((user) {
      if (generation == _generation && user?.uid != uid) stopLocationUpdates();
    });
    _chatSub = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
        .collection(EvaluationFirebase.collectionPath('sos_chats_v2'))
        .doc(chatId)
        .snapshots(includeMetadataChanges: true)
        .listen(
          (snap) {
            if (generation != _generation ||
                snap.metadata.isFromCache ||
                snap.metadata.hasPendingWrites) {
              return;
            }
            final d = snap.data();
            if (d == null ||
                d['active'] != true ||
                d['ownerId'] != uid ||
                d['contactPhone'] != phone) {
              stopLocationUpdates();
            }
          },
          onError: (Object _) {
            if (generation == _generation) stopLocationUpdates();
          },
        );
    _timer = Timer.periodic(updateEvery, (_) => _sendUpdate(generation));
  }

  static Future<void> _sendUpdate(int generation) async {
    if (!_valid(generation) || _busy) return;
    if (_sent >= maxUpdates) {
      stopLocationUpdates();
      return;
    }
    _busy = true;
    final phone = _trackingPhone!;
    final chatId = _trackingChatId!;
    final name = _trackingName;
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!_valid(generation) ||
          !SosPolicy.validCoordinates(p.latitude, p.longitude) ||
          !SosPolicy.freshFix(p.timestamp, DateTime.now())) {
        return;
      }
      final d =
          (await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
                  .collection(EvaluationFirebase.collectionPath('sos_chats_v2'))
                  .doc(chatId)
                  .get(const GetOptions(source: Source.server))
                  .timeout(const Duration(seconds: 8)))
              .data();
      if (!_valid(generation)) return;
      if (d == null ||
          d['active'] != true ||
          d['ownerId'] != _owner ||
          d['contactPhone'] != phone) {
        stopLocationUpdates();
        return;
      }
      _sent++;
      await send(
        phone,
        'SafeCity update $_sent/$maxUpdates: $name has an active SOS. Current location: ${mapsLink(p.latitude, p.longitude)}',
      );
      if (_valid(generation) && _sent >= maxUpdates) stopLocationUpdates();
    } catch (_) {
      /* Skip updates if GPS or server state cannot be confirmed. */
    } finally {
      if (generation == _generation) _busy = false;
    }
  }

  static void stopLocationUpdates() {
    _generation++;
    _busy = false;
    _timer?.cancel();
    _timer = null;
    _authSub?.cancel();
    _authSub = null;
    _chatSub?.cancel();
    _chatSub = null;
    AppSettings.liveLocationSharing.removeListener(_sharingChanged);
    AppSettings.loadFailed.removeListener(_sharingChanged);
    _trackingChatId = null;
    _trackingPhone = null;
    _owner = null;
  }

  static Future<bool> sendSafe(String? phone, String name) async {
    final number = phone ?? _trackingPhone;
    stopLocationUpdates();
    if (number == null || number.trim().isEmpty) return false;
    return send(
      number,
      '$name marked their SOS as ended. Please check in with them. - SafeCity',
    );
  }
}
