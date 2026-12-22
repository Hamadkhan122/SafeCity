import '../services/evaluation_firebase.dart';
import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../widgets/pakistan_map_backdrop.dart';
import 'package:flutter/services.dart';
import '../widgets/brand_logo.dart';
import 'home_screen.dart';
import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _motion;
  Timer? _timer;
  static const _navy = Color(0xFF031A39);
  static const _blue = Color(0xFF24B3FF);

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _timer = Timer(const Duration(milliseconds: 2100), _openApp);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.stop();
      _motion.value = 1;
    } else {
      _motion.forward();
    }
  }

  void _openApp() {
    if (!mounted) return;
    final signedIn = FirebaseAuth.instanceFor(app: EvaluationFirebase.app).currentUser != null;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) =>
            signedIn ? const HomeScreen() : const LoginScreen(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: _navy,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
    child: Scaffold(
      backgroundColor: _navy,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF174C92), _navy, Color(0xFF041329)],
                stops: [0, .47, 1],
              ),
            ),
          ),
          const Positioned.fill(
            child: PakistanMapBackdrop(
              darkSurface: true,
              child: SizedBox.expand(),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, bounds) {
                final width = bounds.maxWidth.clamp(0.0, 520.0).toDouble();
                return Center(
                  child: SizedBox(
                    width: width,
                    child: SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: bounds.maxHeight,
                        ),
                        child: IntrinsicHeight(
                          child: Column(
                            children: [
                              const Spacer(flex: 2),
                              FadeTransition(
                                opacity: CurvedAnimation(
                                  parent: _motion,
                                  curve: const Interval(
                                    0,
                                    .45,
                                    curve: Curves.easeOut,
                                  ),
                                ),
                                child: SizedBox.square(
                                  dimension: width * .62,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      Positioned.fill(
                                        child: CustomPaint(
                                          painter: _Radar(_motion),
                                        ),
                                      ),
                                      BrandLogo(size: width * .40),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: 'Safe',
                                        style: TextStyle(color: Colors.white),
                                      ),
                                      TextSpan(
                                        text: 'City',
                                        style: TextStyle(color: _blue),
                                      ),
                                    ],
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 48,
                                    height: 1.05,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -2,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  'Protect • Report • Respond',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFFC4DBF3),
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              RepaintBoundary(
                                child: AspectRatio(
                                  aspectRatio: 928 / 490,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Image.asset(
                                        'assets/branding/city_map.png',
                                        fit: BoxFit.fill,
                                        excludeFromSemantics: true,
                                      ),
                                      CustomPaint(
                                        painter: _LocationPulse(_motion),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const Spacer(),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 32,
                                ),
                                child: AnimatedBuilder(
                                  animation: _motion,
                                  builder: (_, _) => SizedBox(
                                    width: 150,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: LinearProgressIndicator(
                                        value: _motion.value,
                                        minHeight: 5,
                                        color: _blue,
                                        backgroundColor: const Color(
                                          0xFF294768,
                                        ),
                                        semanticsLabel: 'Opening SafeCity',
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                'Opening SafeCity…',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Color(0xFFE0EDFF),
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Image.asset(
                                'assets/branding/skyline.png',
                                width: width,
                                height: width * .19,
                                fit: BoxFit.cover,
                                excludeFromSemantics: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _Radar extends CustomPainter {
  _Radar(this.motion) : super(repaint: motion);
  final Animation<double> motion;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFF268CF0).withValues(alpha: .26);
    for (final f in [.64, .81, .98]) {
      canvas.drawCircle(center, radius * f, paint);
    }
    canvas.drawCircle(
      center,
      radius * (.62 + .36 * motion.value),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(
          0xFF24B3FF,
        ).withValues(alpha: .32 * (1 - motion.value)),
    );
  }

  @override
  bool shouldRepaint(covariant _Radar oldDelegate) =>
      oldDelegate.motion != motion;
}

class _LocationPulse extends CustomPainter {
  _LocationPulse(this.motion) : super(repaint: motion);
  final Animation<double> motion;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .5, size.height * .48);
    final radius = size.width * (.035 + .08 * motion.value);
    canvas.drawOval(
      Rect.fromCenter(center: center, width: radius * 2, height: radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(
          0xFF55DCFF,
        ).withValues(alpha: .8 * (1 - motion.value)),
    );
  }

  @override
  bool shouldRepaint(covariant _LocationPulse oldDelegate) =>
      oldDelegate.motion != motion;
}
