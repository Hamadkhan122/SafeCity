import 'evaluation_firebase.dart';
import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sos_contact_permission_service.dart';

class SosTrustedContactService {
  SosTrustedContactService._();

  static String _key(String uid) => 'safecity.trusted.contact.v1.$uid';

  static String _phone(String value) => value.replaceAll(RegExp(r'\D'), '');

  static Future<void> save({
    required String contactUid,
    required String phone,
  }) async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    final number = _phone(phone);

    if (uid == null ||
        !SosContactPermissionService.validUid(contactUid) ||
        contactUid == uid ||
        number.length < 7 ||
        number.length > 15) {
      throw ArgumentError('Invalid trusted contact');
    }

    final approved = await SosContactPermissionService.isApproved(
      recipientUid: contactUid,
      ownerUid: uid,
    ).timeout(const Duration(seconds: 5));

    if (!approved) {
      throw StateError('Contact has not approved your account');
    }

    final prefs = await SharedPreferences.getInstance();

    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
      throw StateError('Account changed');
    }

    final saved = await prefs.setString(
      _key(uid),
      jsonEncode({'contactUid': contactUid, 'phone': number}),
    );

    if (!saved) {
      throw StateError('Unable to save trusted contact');
    }
  }

  static Future<String?> resolve(String? phone) async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;

    if (uid == null || phone == null) return null;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid));

      if (raw == null) {
        debugPrint('SafeCity contact: no local trusted-contact link');
        return null;
      }

      final data = jsonDecode(raw);

      if (data is! Map || data['phone'] != _phone(phone)) {
        debugPrint(
          'SafeCity contact: saved contact does not match trusted link',
        );
        return null;
      }

      final contactUid = data['contactUid'];

      if (contactUid is! String ||
          contactUid == uid ||
          !SosContactPermissionService.validUid(contactUid)) {
        return null;
      }

      final approved = await SosContactPermissionService.isApproved(
        recipientUid: contactUid,
        ownerUid: uid,
      ).timeout(const Duration(seconds: 5));

      if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
        return null;
      }

      debugPrint(
        approved
            ? 'SafeCity contact: approval confirmed'
            : 'SafeCity contact: approval missing or revoked',
      );
      return approved ? contactUid : null;
    } on FirebaseException catch (error) {
      debugPrint('SafeCity contact: Firebase ${error.code}');
      return null;
    } on TimeoutException {
      debugPrint('SafeCity contact: approval check timed out');
      return null;
    } catch (_) {
      debugPrint('SafeCity contact: trusted link unavailable');
      return null;
    }
  }

  static Future<void> clear() async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;

    if (uid == null) return;

    final prefs = await SharedPreferences.getInstance();

    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
      throw StateError('Account changed');
    }

    if (!await prefs.remove(_key(uid))) {
      throw StateError('Unable to remove trusted contact');
    }
  }
}
