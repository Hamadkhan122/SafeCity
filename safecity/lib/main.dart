import 'services/evaluation_firebase.dart';
import 'theme/app_appearance.dart';
import 'widgets/pakistan_map_backdrop.dart';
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
import 'services/route_demo_access.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await EvaluationFirebase.init();

  await AppSettings.load();
  await AppAppearance.load();
  if (!EvaluationFirebase.enabled) {
    await AnalyticsService.init();
    await CrashlyticsService.init();
    await PerformanceService.init();
    AccidentDetectionService.init();
  }

  runApp(const SafeCityApp());
  RouteDemoAccess.init();
  if (!EvaluationFirebase.enabled) {
    SosPushService.init();
    SosPushNavigation.init();
    // Pop-up incident alerts through native service.
    IncidentAlertBridge.init();
  }
}

class SafeCityApp extends StatelessWidget {
  const SafeCityApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppearancePreferences>(
      valueListenable: AppAppearance.preferences,
      builder: (context, appearance, _) => MaterialApp(
        debugShowCheckedModeBanner: false,
        navigatorKey: AccidentDetectionService.navigatorKey,
        title: 'SafeCity',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: appearance.mode,
        themeAnimationDuration: Duration.zero,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          return MediaQuery(
            data: media.copyWith(
              textScaler: appearance.percent == 100
                  ? media.textScaler
                  : AppearanceTextScaler(
                      media.textScaler,
                      appearance.percent / 100,
                    ),
            ),
            child: PakistanMapBackdrop(
              fullPage: true,
              child: EvaluationFirebase.banner(child ?? const SizedBox.shrink()),
            ),
          );
        },
        home: const SplashScreen(),
      ),
    );
  }
}
