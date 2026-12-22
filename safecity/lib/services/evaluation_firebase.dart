import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Private evaluation on the same Firebase project, but separate document paths.
class EvaluationFirebase {
  EvaluationFirebase._();
  static const enabled = bool.fromEnvironment('SAFECITY_EVALUATION');
  static const cloud = enabled && bool.fromEnvironment('SAFECITY_EVALUATION_CLOUD');
  static const projectId = 'demo-safecity-evaluation';
  static FirebaseApp? _local;
  static FirebaseApp get app => enabled && !cloud
      ? (_local ?? (throw StateError('Evaluation Firebase not initialized')))
      : Firebase.app();

  static String collectionPath(String name) =>
      cloud ? 'fyp_evaluation/fyp2026/$name' : name;

  static Future<void> init() async {
    if (!enabled) return;
    if (!cloud) {
      if (kReleaseMode) {
        throw StateError('Local evaluation must not use a release build.');
      }
      _local = await Firebase.initializeApp(
        name: 'SafeCityEvaluation',
        options: const FirebaseOptions(
          apiKey: 'fake-api-key',
          appId: '1:1234567890:android:abcdef1234567890',
          messagingSenderId: '1234567890',
          projectId: projectId,
        ),
      );
      await FirebaseAuth.instanceFor(app: app).useAuthEmulator(
        '127.0.0.1', 9097, automaticHostMapping: false,
      );
      final db = FirebaseFirestore.instanceFor(app: app);
      db.settings = const Settings(persistenceEnabled: false);
      db.useFirestoreEmulator('127.0.0.1', 8087, automaticHostMapping: false);
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await const MethodChannel('safecity/alerts').invokeMethod<void>('stop');
    }
  }
  static Widget banner(Widget child) => !enabled
      ? child
      : Column(
          children: [
            Expanded(child: child),
            const Material(
              color: Color(0xff854d0e),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: Text(
                    'Evaluation data · not live safety',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            ),
          ],
        );
}
