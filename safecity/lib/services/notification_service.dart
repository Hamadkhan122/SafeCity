import 'evaluation_firebase.dart';
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/notification_model.dart';

class NotificationFeed {
  final List<NotificationModel> items;
  final bool fromCache;
  const NotificationFeed(this.items, {required this.fromCache});
  int get unread => items.where((n) => !n.isRead).length;
}

/// Read receipts are intentionally local and keyed by Firebase account.
/// Never update the shared Firestore isRead field for a user's read action.
class NotificationReadStore {
  static final _changes = StreamController<String>.broadcast();
  static Future<void> _queue = Future<void>.value();
  static String keyFor(String uid) => 'safecity.notification.read.v1.$uid';
  Stream<String> get changes => _changes.stream;

  Future<Set<String>> read(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(keyFor(uid)) ?? const <String>[]).toSet();
  }

  Future<void> mark(String uid, Iterable<String> ids) {
    final incoming = ids.where((id) => id.isNotEmpty).toSet();
    final operation = _queue.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final key = keyFor(uid);
      final all = (prefs.getStringList(key) ?? const <String>[]).toSet();
      if (all.containsAll(incoming)) return;
      all.addAll(incoming);
      try {
        if (!await prefs.setStringList(key, all.toList())) {
          throw StateError('Unable to save read status');
        }
      } catch (_) {
        await prefs.reload();
        rethrow;
      }
      _changes.add(uid);
    });
    // A failed write must not poison the queue for subsequent operations.
    _queue = operation.then<void>((_) {}, onError: (Object e, StackTrace s) {});
    return operation;
  }
}

class NotificationService {
  final _store = NotificationReadStore();
  CollectionReference<Map<String, dynamic>> get _collection =>
      FirebaseFirestore.instanceFor(app: EvaluationFirebase.app).collection(EvaluationFirebase.collectionPath('notifications'));

  static List<NotificationModel> forAccount(
    Iterable<NotificationModel> items,
    String uid,
    Set<String> readIds,
  ) {
    final seen = <String>{};
    return List<NotificationModel>.unmodifiable([
      for (final n in items)
        if (n.userId != uid && seen.add(n.id))
          n.withRead(readIds.contains(n.id)),
    ]);
  }

  /// Explicit refresh only; the existing snapshots subscription remains active.
  Future<void> refreshFromServer() async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) throw StateError('Sign in required');
    await _collection
        .orderBy('createdAt', descending: true)
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 12));
    if (FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid != uid) {
      throw StateError('Account changed');
    }
  }

  Stream<NotificationFeed> feedStream() {
    late final StreamController<NotificationFeed> controller;
    StreamSubscription<User?>? authSub;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? reportSub;
    StreamSubscription<String>? readSub;
    int generation = 0;
    String? uid;
    List<NotificationModel>? raw;
    Set<String>? readIds;
    bool cached = true;
    bool active = true;
    bool valid(int run) => active && run == generation;
    void publish() {
      final account = uid;
      final items = raw;
      final reads = readIds;
      if (!active || account == null || items == null || reads == null) return;
      controller.add(
        NotificationFeed(forAccount(items, account, reads), fromCache: cached),
      );
    }

    void fail(Object error, StackTrace stack) {
      if (active) controller.addError(error, stack);
    }

    Future<void> switchAccount(User? user) async {
      final run = ++generation;
      uid = user?.uid;
      raw = null;
      readIds = null;
      await reportSub?.cancel();
      if (!valid(run)) return;
      final account = uid;
      if (account == null) {
        controller.add(const NotificationFeed([], fromCache: true));
        return;
      }
      // Clear the prior account's view before starting the new subscription.
      controller.add(const NotificationFeed([], fromCache: true));
      try {
        final reads = await _store.read(account);
        if (!valid(run)) return;
        readIds = reads;
        reportSub = _collection
            .orderBy('createdAt', descending: true)
            .snapshots(includeMetadataChanges: true)
            .listen(
              (snap) {
                if (!valid(run)) return;
                raw = snap.docs.map(NotificationModel.fromDoc).toList();
                cached = snap.metadata.isFromCache;
                publish();
              },
              onError: (Object error, StackTrace stack) {
                if (valid(run)) fail(error, stack);
              },
            );
      } catch (e, s) {
        if (valid(run)) fail(e, s);
      }
    }

    controller = StreamController<NotificationFeed>(
      onListen: () {
        readSub = _store.changes.listen((account) async {
          final run = generation;
          if (account != uid) return;
          try {
            final reads = await _store.read(account);
            if (!valid(run)) return;
            readIds = reads;
            publish();
          } catch (e, s) {
            if (valid(run)) fail(e, s);
          }
        });
        authSub = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).authStateChanges().listen(
          switchAccount,
          onError: fail,
        );
      },
      onCancel: () async {
        active = false;
        generation++;
        await authSub?.cancel();
        await reportSub?.cancel();
        await readSub?.cancel();
      },
    );
    return controller.stream;
  }

  Stream<List<NotificationModel>> notificationsStream() =>
      feedStream().map((f) => f.items);

  Stream<int> unreadCountStream() =>
      feedStream().map((f) => f.unread).distinct();

  /// Home banner only consumes the newest server-confirmed, unread alert.
  /// Its existing listener does not handle stream errors, so recover here.
  Stream<NotificationModel?> latestNotificationStream() => feedStream()
      .map<NotificationModel?>((f) {
        if (f.fromCache || f.items.isEmpty || f.items.first.isRead) return null;
        return f.items.first;
      })
      .transform(
        StreamTransformer<NotificationModel?, NotificationModel?>.fromHandlers(
          handleError: (error, stack, sink) => sink.add(null),
        ),
      )
      .distinct((a, b) => a?.id == b?.id);

  Future<void> markAsRead(String id) => markAllAsRead([id]);

  Future<void> markAllAsRead(Iterable<String> ids) async {
    final uid = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser?.uid;
    if (uid == null) throw StateError('Sign in to save read status');
    await _store.mark(uid, ids);
  }

  /// Stable report document ID prevents a retry from creating a second alert.
  /// Legacy callers can omit reportDocId; their behavior remains compatible.
  Future<void> createNotification({
    required String title,
    required String message,
    required String category,
    required double latitude,
    required double longitude,
    String? userId,
    String? reportDocId,
  }) async {
    if (!NotificationModel.validCoordinates(latitude, longitude)) {
      throw ArgumentError('Invalid incident coordinates');
    }
    final data = <String, dynamic>{
      'userId': userId,
      'title': title,
      'message': message,
      'category': category,
      'latitude': latitude,
      'longitude': longitude,
      'createdAt': FieldValue.serverTimestamp(),
      'isRead': false,
    };
    if (reportDocId == null || reportDocId.isEmpty) {
      await _collection.add(data);
      return;
    }
    final ref = _collection.doc('report_$reportDocId');
    await FirebaseFirestore.instanceFor(app: EvaluationFirebase.app).runTransaction((tx) async {
      if ((await tx.get(ref)).exists) return;
      tx.set(ref, data);
    });
  }
}
