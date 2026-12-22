import 'evaluation_firebase.dart';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Only the Worker can resolve an email. No public user collection queries.
class SosEmailContactService {
  SosEmailContactService._();
  static const _base = 'https://safecity-notifications.rf7901219.workers.dev';

  static String? normalize(String value) {
    final email = value.trim().toLowerCase();
    return email.length <= 254 &&
            RegExp(r'^[^\s@/]+@[^\s@/]+\.[^\s@/]+$').hasMatch(email)
        ? email
        : null;
  }

  static Future<Map<String, dynamic>> _request(
    String email,
    String action,
  ) async {
    final auth = FirebaseAuth.instanceFor(app: EvaluationFirebase.app);
    final user = auth.currentUser;
    final target = normalize(email);
    if (user == null ||
        !user.emailVerified ||
        target == null ||
        target == normalize(user.email ?? '')) {
      throw StateError('Verified email and another contact required');
    }
    final token = await user.getIdToken().timeout(const Duration(seconds: 5));
    if (token == null || auth.currentUser?.uid != user.uid) {
      throw StateError('Account changed');
    }
    final response = await http
        .post(
          Uri.parse('$_base/contact/email'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'email': target, 'action': action}),
        )
        .timeout(const Duration(seconds: 9));
    debugPrint('SafeCity email contact: $action HTTP ${response.statusCode}');
    if (auth.currentUser?.uid != user.uid || response.statusCode != 200) {
      throw StateError('Contact service not confirmed');
    }
    final result = jsonDecode(response.body);
    if (result is! Map<String, dynamic>) throw StateError('Invalid response');
    return result;
  }

  /// No recipient UID is returned before the receiving account has accepted.
  static Future<bool> request(String email) async =>
      (await _request(email, 'request'))['status'] == 'linked';

  static Future<String?> resolve(String? email) async {
    if (normalize(email ?? '') == null ||
        FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.emailVerified != true) {
      return null;
    }
    try {
      final result = await _request(email!, 'resolve');
      final uid = result['contactUid'];
      if (result['status'] == 'linked' &&
          uid is String &&
          RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(uid) &&
          uid != FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid) {
        return uid;
      }
    } catch (_) {
      debugPrint('SafeCity email contact: approval not confirmed');
    }
    return null;
  }

  static Stream<QuerySnapshot<Map<String, dynamic>>> inbox(String uid) =>
      FirebaseFirestore.instanceFor(app: EvaluationFirebase.app)
          .collection(EvaluationFirebase.collectionPath('sos_email_requests'))
          .doc(uid)
          .collection('owners')
          .snapshots(includeMetadataChanges: true);

  /// Recipient-only transaction: acceptance and existing SOS permission are
  /// inseparable. Decline/revoke removes permission for new messages/location.
  static Future<void> decide(String ownerUid, bool accept) async {
    final user = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser;
    if (user == null ||
        ownerUid == user.uid ||
        !RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(ownerUid)) {
      throw StateError('Invalid account');
    }
    if (accept && !user.emailVerified) throw StateError('Verify email first');
    final db = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app);
    final request = db
        .collection(EvaluationFirebase.collectionPath('sos_email_requests'))
        .doc(user.uid)
        .collection('owners')
        .doc(ownerUid);
    final permission = db
        .collection(EvaluationFirebase.collectionPath('sos_contact_permissions'))
        .doc(user.uid)
        .collection('owners')
        .doc(ownerUid);
    await db
        .runTransaction((tx) async {
          final invitation = (await tx.get(request)).data();
          final grant = await tx.get(permission);
          if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != user.uid ||
              invitation == null ||
              (accept && invitation['recipientEmail'] != user.email)) {
            throw StateError('Invitation unavailable for this account');
          }
          if (accept) {
            if (!grant.exists) tx.set(permission, {'allowed': true});
            if (grant.exists && grant.data()?['allowed'] != true) {
              throw StateError('Existing approval unavailable');
            }
          } else if (grant.exists) {
            tx.delete(permission);
          }
          tx.update(request, {'status': accept ? 'accepted' : 'revoked'});
        })
        .timeout(const Duration(seconds: 12));
  }
}
