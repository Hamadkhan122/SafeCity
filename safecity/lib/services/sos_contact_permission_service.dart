import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class SosContactPermissionService {
  SosContactPermissionService._();

  static bool validUid(String uid) {
    return uid.isNotEmpty &&
        uid.length <= 128 &&
        !uid.contains('/') &&
        uid != '.' &&
        uid != '..' &&
        uid.trim() == uid;
  }

  static DocumentReference<Map<String, dynamic>> _ref(
    String recipientUid,
    String ownerUid,
  ) {
    if (!validUid(recipientUid) ||
        !validUid(ownerUid) ||
        recipientUid == ownerUid) {
      throw ArgumentError('Invalid contact account');
    }

    return FirebaseFirestore.instance
        .collection('sos_contact_permissions')
        .doc(recipientUid)
        .collection('owners')
        .doc(ownerUid);
  }

  static Future<bool> isApproved({
    required String recipientUid,
    required String ownerUid,
  }) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null || (uid != recipientUid && uid != ownerUid)) {
      throw StateError('Unauthorized contact check');
    }

    final snapshot = await _ref(
      recipientUid,
      ownerUid,
    ).get(const GetOptions(source: Source.server));

    if (FirebaseAuth.instance.currentUser?.uid != uid) {
      throw StateError('Account changed');
    }

    return snapshot.exists && snapshot.data()?['allowed'] == true;
  }

  static Future<void> approve(String ownerUid) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      throw StateError('Sign in required');
    }

    final ref = _ref(uid, ownerUid);

    await FirebaseFirestore.instance.runTransaction((transaction) async {
      if (FirebaseAuth.instance.currentUser?.uid != uid) {
        throw StateError('Account changed');
      }

      final existing = await transaction.get(ref);

      if (!existing.exists) {
        transaction.set(ref, {'allowed': true});
      }
    });
  }

  static Future<void> revoke(String ownerUid) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    if (uid == null) {
      throw StateError('Sign in required');
    }

    await _ref(uid, ownerUid).delete();
  }
}
