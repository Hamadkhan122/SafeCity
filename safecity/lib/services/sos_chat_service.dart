import 'evaluation_firebase.dart';
// SafeCity - Emergency Live Chat (inside the app)
// =====================================================
// Firestore:
//   sos_chats_v2/{chatId}
//     ownerId, ownerName, ownerPhone      -> person who pressed SOS
//     contactUid, contactName, contactPhone -> emergency contact
//     participants: [ownerId, contactUid?]
//     active, reason, alertId, latitude, longitude, locationUpdatedAt,
//     createdAt, endedAt
//   sos_chats_v2/{chatId}/messages/{id}
//     senderId, senderName, text, type (text | location | alert | system),
//     latitude?, longitude?, createdAt
//
// The emergency contact joins the chat automatically if they also use
// SafeCity (one-time accepted email contact). They see a red "needs help" banner
// on their Home screen and can reply in real time.

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'sos_push_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'sms_service.dart';
import 'sos_policy.dart';
import 'sos_phone_contact_service.dart';
import 'sos_email_contact_service.dart';

class SosChatService {
  SosChatService._();

  static final FirebaseFirestore _db = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app);

  static CollectionReference<Map<String, dynamic>> get chats =>
      _db.collection(EvaluationFirebase.collectionPath('sos_chats_v2'));

  static String phoneKey(String phone) =>
      SosPhoneContactService.normalize(phone) ?? phone.trim();

  // Legacy API retained for callers; unverified numbers never resolve accounts.
  static Future<String?> findUserByPhone(String phone) async => null;

  /// Return the current owner's active chat without implicitly ending an SOS.
  static Future<String?> activeChatId() async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) return null;
    final q = await chats
        .where('ownerId', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));
    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
      throw StateError('Account changed');
    }
    final active = q.docs.where((d) => d.data()['active'] == true).toList();
    active.sort((a, b) {
      final at = a.data()['createdAt'], bt = b.data()['createdAt'];
      final am = at is Timestamp ? at.millisecondsSinceEpoch : 0;
      final bm = bt is Timestamp ? bt.millisecondsSinceEpoch : 0;
      return bm.compareTo(am);
    });
    return active.isEmpty ? null : active.first.id;
  }

  static final Set<String> _starting = {};

  /// Create or reuse a chat. Same-process guard; cross-device uniqueness needs backend support.
  static Future<String> startChat({
    required double? latitude,
    required double? longitude,
    String? contactName,
    String? contactPhone,
    String? contactEmail,
    String? alertId,
    String reason = 'SOS',
    bool resendAlert = false,
  }) async {
    final me = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
    final hasLocation = SosPolicy.validCoordinates(latitude, longitude);
    if (me == null ||
        (!hasLocation && (latitude != null || longitude != null))) {
      throw StateError('Invalid SOS session');
    }
    if (!_starting.add(me.uid)) {
      throw StateError('Emergency chat already starting');
    }
    try {
      final normalized = SosPhoneContactService.normalize(contactPhone ?? '');
      final contactUid = await SosEmailContactService.resolve(contactEmail);
      final storedPhone = normalized ?? contactPhone;

      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != me.uid) {
        throw StateError('Account changed');
      }

      String? replacedPrivateId;
      final existing = await activeChatId();
      if (existing != null) {
        final current =
            (await chats
                    .doc(existing)
                    .get(const GetOptions(source: Source.server)))
                .data();
        if (current == null ||
            phoneKey((current['contactPhone'] ?? '').toString()) !=
                phoneKey(contactPhone ?? '')) {
          throw StateError(
            'Open and end the previous emergency chat before changing chat contact',
          );
        }
        if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != me.uid) {
          throw StateError('Account changed');
        }
        if (current['contactUid'] == contactUid &&
            current['contactMode'] != 'phone') {
          if (hasLocation) {
            await updateLocation(existing, latitude!, longitude!);
          }
          if (resendAlert && contactUid != null) {
            await sendMessage(
              existing,
              text: '$reason — I need help.',
              urgent: true,
            );
          }
          return existing;
        }
        // Never attach a new recipient to historical private messages.
        // Replace only an owner-only session; do not silently end a shared SOS.
        if (current['contactUid'] != null || contactUid == null) {
          throw StateError(
            'Existing shared SOS must be ended before changing recipient',
          );
        }
        // An explicit new SOS can replace the old private session atomically.
        // Opening an existing private chat must not stop its SMS updates.
        if (!resendAlert) {
          return existing;
        }
        replacedPrivateId = existing;
      }
      final userDoc = await _db
          .collection(EvaluationFirebase.collectionPath('users'))
          .doc(me.uid)
          .get(const GetOptions(source: Source.server));
      final u = userDoc.data() ?? {};
      final myName = (u['fullName'] ?? me.email ?? 'SafeCity user').toString();

      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != me.uid) {
        throw StateError('Account changed');
      }
      final ref = chats.doc();
      final text = hasLocation
          ? '$reason — I need help. My current location is attached.'
          : '$reason — I need help. GPS location unavailable.';
      final batch = _db.batch();
      batch.set(ref, {
        'chatId': ref.id,
        'ownerId': me.uid,
        'ownerName': myName,
        'ownerPhone': me.phoneNumber ?? (u['phone'] ?? '').toString(),
        'contactUid': contactUid,
        'contactName': contactName,
        'contactPhone': storedPhone,
        if (contactUid != null) 'contactMode': 'manual',
        'participants': [me.uid, if (contactUid != null) contactUid],
        'active': true,
        'reason': reason,
        'alertId': alertId,
        'latitude': latitude,
        'longitude': longitude,
        'locationUpdatedAt': hasLocation ? FieldValue.serverTimestamp() : null,
        'createdAt': FieldValue.serverTimestamp(),
        'lastMessage': text,
        'lastMessageAt': FieldValue.serverTimestamp(),
      });
      final initialMessage = ref.collection('messages').doc();
      batch.set(initialMessage, {
        'senderId': me.uid,
        'senderName': myName,
        'text': text,
        'type': 'alert',
        if (hasLocation) 'latitude': latitude,
        if (hasLocation) 'longitude': longitude,
        'createdAt': FieldValue.serverTimestamp(),
      });
      if (replacedPrivateId != null) {
        final previous = chats.doc(replacedPrivateId);
        const endedText = 'Private session replaced by a new shared SOS.';
        batch.update(previous, {
          'active': false,
          'endedAt': FieldValue.serverTimestamp(),
          'lastMessage': endedText,
          'lastMessageAt': FieldValue.serverTimestamp(),
        });
        batch.set(previous.collection('messages').doc(), {
          'senderId': 'system',
          'senderName': 'SafeCity',
          'text': endedText,
          'type': 'system',
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
      if (contactUid != null) {
        unawaited(
          SosPushService.notifyMessage(me.uid, ref.id, initialMessage.id),
        );
      }
      return ref.id;
    } finally {
      _starting.remove(me.uid);
    }
  }

  /// Active chats where the current user is owner or contact.
  static Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>
  myActiveChats(String uid) {
    return chats
        .where("participants", arrayContains: uid)
        .snapshots(includeMetadataChanges: true)
        .map((s) => s.docs.where((d) => d.data()["active"] == true).toList());
  }

  static Stream<DocumentSnapshot<Map<String, dynamic>>> chat(String chatId) =>
      chats.doc(chatId).snapshots(includeMetadataChanges: true);

  static Stream<QuerySnapshot<Map<String, dynamic>>> messages(String chatId) =>
      chats
          .doc(chatId)
          .collection("messages")
          .orderBy("createdAt", descending: true)
          .limit(200)
          .snapshots(includeMetadataChanges: true);

  static Future<void> sendMessage(
    String chatId, {
    required String text,
    String type = 'text',
    double? latitude,
    double? longitude,
    bool urgent = false,
  }) async {
    final me = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
    if (me == null || text.trim().isEmpty) {
      throw StateError('Message unavailable');
    }
    if (type == 'location' &&
        !SosPolicy.validCoordinates(latitude, longitude)) {
      throw StateError('Invalid location');
    }
    final ref = chats.doc(chatId);
    final msg = ref.collection('messages').doc();
    final hasContact = await _db.runTransaction<bool>((tx) async {
      final d = (await tx.get(ref)).data();
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != me.uid ||
          d == null ||
          d['active'] != true ||
          d['contactUid'] is! String ||
          d['participants'] is! List ||
          !(d['participants'] as List).contains(me.uid)) {
        throw StateError('Chat inactive or unavailable');
      }
      final name = d['ownerId'] == me.uid ? d['ownerName'] : d['contactName'];
      tx.set(msg, {
        'senderId': me.uid,
        'senderName': (name ?? me.email ?? 'SafeCity user').toString(),
        'text': text.trim(),
        'type': type,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (urgent) 'urgent': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(ref, {
        'lastMessage': text.trim(),
        'lastMessageAt': FieldValue.serverTimestamp(),
      });
      return d['contactUid'] is String;
    });
    if (hasContact) {
      unawaited(SosPushService.notifyMessage(me.uid, chatId, msg.id));
    }
  }

  static Future<void> updateLocation(
    String chatId,
    double lat,
    double lng, {
    bool automatic = false,
  }) async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null || !SosPolicy.validCoordinates(lat, lng)) {
      throw StateError('Invalid location update');
    }
    if (automatic && !SosPolicy.sharingAllowed) return;
    final ref = chats.doc(chatId);
    await _db.runTransaction((tx) async {
      final d = (await tx.get(ref)).data();
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid ||
          d == null ||
          d['active'] != true ||
          d['ownerId'] != uid) {
        throw StateError('Chat not active');
      }
      if (automatic && !SosPolicy.sharingAllowed) return;
      tx.update(ref, {
        'latitude': lat,
        'longitude': lng,
        'locationUpdatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  static Future<void> endChat(
    String chatId, {
    String text = 'SOS ended — the user marked themselves safe.',
  }) async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) throw StateError('Sign in required');
    final ref = chats.doc(chatId);
    final msg = ref.collection('messages').doc();
    SmsService.stopLocationUpdates();
    final hasContact = await _db.runTransaction<bool>((tx) async {
      final d = (await tx.get(ref)).data();
      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid ||
          d == null ||
          d['ownerId'] != uid) {
        throw StateError('Only the owner can end SOS');
      }
      if (d['active'] != true) return false;
      tx.set(msg, {
        'senderId': 'system',
        'senderName': 'SafeCity',
        'text': text,
        'type': 'system',
        'createdAt': FieldValue.serverTimestamp(),
      });
      tx.update(ref, {
        'active': false,
        'endedAt': FieldValue.serverTimestamp(),
        'lastMessage': text,
        'lastMessageAt': FieldValue.serverTimestamp(),
      });
      return d['contactUid'] is String;
    });
    if (hasContact) {
      unawaited(SosPushService.notifyMessage(uid, chatId, msg.id));
    }
  }
}
