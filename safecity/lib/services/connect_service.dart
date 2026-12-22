import 'evaluation_firebase.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'sos_push_service.dart';

class ConnectService {
  ConnectService(this.uid);
  final String uid;
  final FirebaseFirestore db = FirebaseFirestore.instanceFor(app: EvaluationFirebase.app);
  static const maxContacts = 50;
  static const maxRecipients = 10;
  static String? parseId(String input) {
    final s = input.trim();
    final match = RegExp(r'^SC-([A-Za-z0-9_-]{20,128})$').firstMatch(s);
    return match?.group(1);
  }

  static String chatId(String a, String b) {
    final pair = [a, b]..sort();
    return pair.join('~');
  }

  static String? phone(String input) {
    var s = input.trim().replaceAll(RegExp(r'[\s()-]'), '');
    if (RegExp(r'^03\d{9}$').hasMatch(s)) s = '+92${s.substring(1)}';
    if (!RegExp(r'^\+?[0-9]{7,15}$').hasMatch(s)) return null;
    return s;
  }

  void check() {
    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
      throw StateError('Account changed. Reopen Connect.');
    }
  }

  CollectionReference<Map<String, dynamic>> get directory =>
      db.collection(EvaluationFirebase.collectionPath('connect_directory'));
  CollectionReference<Map<String, dynamic>> get contacts =>
      db.collection(EvaluationFirebase.collectionPath('connect_private')).doc(uid).collection('contacts');
  CollectionReference<Map<String, dynamic>> get blocks =>
      db.collection(EvaluationFirebase.collectionPath('connect_private')).doc(uid).collection('blocks');
  CollectionReference<Map<String, dynamic>> get chats =>
      db.collection(EvaluationFirebase.collectionPath('connect_chats'));
  String get myId => 'SC-$uid';
  Future<void> activate() async {
    check();
    final user = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser!;
    await user.reload();
    check();
    await FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser!.getIdToken(true);
    check();
    if (!FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser!.emailVerified) {
      throw StateError('Verify your existing sign-in email first.');
    }
    final data =
        (await db
                .collection(EvaluationFirebase.collectionPath('users'))
                .doc(uid)
                .get(const GetOptions(source: Source.server)))
            .data();
    check();
    final raw = (data?['fullName'] ?? user.displayName ?? 'SafeCity user')
        .toString()
        .trim();
    final name = raw.isEmpty
        ? 'SafeCity user'
        : raw.substring(0, raw.length > 80 ? 80 : raw.length);
    await directory.doc(uid).set({'name': name, 'enabled': true});
  }

  Future<Map<String, dynamic>> lookup(String input) async {
    check();
    final other = parseId(input);
    if (other == null || other == uid) {
      throw StateError('Enter another userâ€™s valid SafeCity ID.');
    }
    final doc = await directory
        .doc(other)
        .get(const GetOptions(source: Source.server));
    check();
    if (doc.data()?['enabled'] != true) {
      throw StateError('Contact is unavailable or has not enabled Connect.');
    }
    return {'uid': other, 'name': doc.data()!['name']};
  }

  Future<void> saveContact({
    required String name,
    required String number,
    String? peer,
    String? existingId,
  }) async {
    check();
    final n = name.trim();
    final p = number.trim().isEmpty ? '' : phone(number);
    if (n.isEmpty ||
        n.length > 80 ||
        p == null ||
        (peer == null && p.isEmpty)) {
      throw StateError('Enter a name and a valid phone or SafeCity ID.');
    }
    final all = await contacts
        .limit(maxContacts + 1)
        .get(const GetOptions(source: Source.server));
    check();
    if (existingId == null && all.size >= maxContacts) {
      throw StateError('Contact limit: 50.');
    }
    if (all.docs.any(
      (d) =>
          d.id != existingId &&
          ((peer != null && d.data()['peer'] == peer) ||
              (p.isNotEmpty && d.data()['phone'] == p)),
    )) {
      throw StateError('Contact already saved.');
    }
    await (existingId == null ? contacts.doc() : contacts.doc(existingId)).set({
      'name': n,
      'phone': p,
      'peer': peer ?? '',
    });
  }

  Future<void> send(
    String peer,
    String text, {
    double? latitude,
    double? longitude,
  }) async {
    check();
    final msg = text.trim();
    if (peer == uid || msg.isEmpty || msg.length > 2000) {
      throw StateError('Invalid message.');
    }
    if ((latitude == null) != (longitude == null) ||
        (latitude != null &&
            (!latitude.isFinite ||
                !longitude!.isFinite ||
                latitude.abs() > 90 ||
                longitude.abs() > 180))) {
      throw StateError('Invalid location.');
    }
    final pair = [uid, peer]..sort();
    final chat = chats.doc(chatId(uid, peer));
    final batch = db.batch();
    batch.set(chat, {
      'participants': pair,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    final messageRef = chat.collection('messages').doc();
    batch.set(messageRef, {
      'senderId': uid,
      'text': msg,
      'latitude': latitude,
      'longitude': longitude,
      'createdAt': FieldValue.serverTimestamp(),
    });
    check();
    await batch.commit();
    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid == uid) {
      unawaited(
        SosPushService.notifyMessage(
          uid,
          chat.id,
          messageRef.id,
          connect: true,
        ),
      );
    }
  }

  Future<void> setBlocked(String peer, bool blocked) async {
    check();
    if (blocked) {
      await blocks.doc(peer).set({'blocked': true});
    } else {
      await blocks.doc(peer).delete();
    }
  }
}
