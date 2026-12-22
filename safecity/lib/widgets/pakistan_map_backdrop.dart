import 'package:flutter/material.dart';

/// A shared, decorative viewport background. Never intercepts touches.
/// Full-page motion is outside the Navigator's scrollable route content.
class PakistanMapBackdrop extends StatefulWidget {
  const PakistanMapBackdrop({
    super.key,
    required this.child,
    this.darkSurface = false,
    this.fullPage = false,
  });

  final Widget child;
  final bool darkSurface;
  final bool fullPage;

  @override
  State<PakistanMapBackdrop> createState() => _PakistanMapBackdropState();
}

class _SharedPakistanMap extends InheritedWidget {
  const _SharedPakistanMap({required super.child});

  @override
  bool updateShouldNotify(_SharedPakistanMap oldWidget) => false;
}

class _PakistanMapBackdropState extends State<PakistanMapBackdrop>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _motion = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );
  bool _shared = false;
  bool _motionAllowed = false;
  bool _foreground = true;

  bool get _drawOwnMap => widget.fullPage || widget.darkSurface || !_shared;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shared =
        context.dependOnInheritedWidgetOfExactType<_SharedPakistanMap>() !=
        null;
    final media = MediaQuery.of(context);
    _motionAllowed =
        TickerMode.of(context) &&
        !media.disableAnimations &&
        !media.accessibleNavigation;
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant PakistanMapBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncMotion();
  }

  void _syncMotion() {
    if (_drawOwnMap && _motionAllowed && _foreground) {
      if (!_motion.isAnimating) _motion.repeat(reverse: true);
    } else {
      _motion.stop();
      if (!_motionAllowed) _motion.value = .5;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_drawOwnMap) return widget.child;
    final dark =
        widget.darkSurface || Theme.of(context).brightness == Brightness.dark;
    final tint = dark ? const Color(0xFF80BFFF) : const Color(0xFF3975B6);
    final base = dark ? const Color(0xFF0B1425) : const Color(0xFFF0F3FA);
    return Stack(
      fit: widget.fullPage ? StackFit.expand : StackFit.passthrough,
      children: [
        if (widget.fullPage) Positioned.fill(child: ColoredBox(color: base)),
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: ClipRect(
                child: RepaintBoundary(
                  child: AnimatedBuilder(
                    animation: _motion,
                    child: Opacity(
                      opacity: widget.darkSurface ? .28 : (dark ? .38 : .32),
                      child: Image.asset(
                        'assets/pakistan_map.png',
                        color: tint,
                        colorBlendMode: BlendMode.srcIn,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
                    ),
                    builder: (context, child) {
                      final t = Curves.easeInOut.transform(_motion.value);
                      return FractionallySizedBox(
                        widthFactor: widget.darkSurface ? .92 : .96,
                        heightFactor: .94,
                        child: Transform.translate(
                          key: widget.fullPage
                              ? const ValueKey('pakistan-map-viewport-motion')
                              : null,
                          offset: Offset(42 * (t - .5), 68 * (t - .5)),
                          child: Transform.scale(
                            scale: .94 + .14 * t,
                            child: child,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.fullPage)
          _SharedPakistanMap(child: widget.child)
        else
          widget.child,
      ],
    );
  }
}
