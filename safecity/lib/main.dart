import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';

import 'firebase_options.dart';
import 'screens/splash_screen.dart';
import 'services/accident_detection_service.dart';
import 'services/incident_alert_bridge.dart';
import 'services/settings_service.dart';
import 'services/sos_push_service.dart';
import 'theme/app_theme.dart';
import 'services/sos_push_navigation.dart';
import 'services/analytics_service.dart';
import 'services/crashlytics_service.dart';
import 'services/performance_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  await AppSettings.load();
  await AnalyticsService.init();
  await CrashlyticsService.init();
  await PerformanceService.init();
  AccidentDetectionService.init();

  runApp(const SafeCityApp());
  SosPushService.init();
  SosPushNavigation.init();
  // Pop-up incident alerts through native service.
  IncidentAlertBridge.init();
}

class SafeCityApp extends StatelessWidget {
  const SafeCityApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: AccidentDetectionService.navigatorKey,
      title: 'SafeCity',

      // Centralized Theme System
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.light,

      home: const SplashScreen(),
    );
  }
}
