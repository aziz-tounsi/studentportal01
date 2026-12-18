import 'package:flutter/material.dart';

/// Opening splash/guard screen shown while verifying the admin session.
class AdminStartupGuardScreen extends StatelessWidget {
  final String? message;

  const AdminStartupGuardScreen({super.key, this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                'assets/images/app_logo.png',
                width: 96,
                height: 96,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'Talim',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 20),
            const StartupPillLoader(),
            if (message != null && message!.trim().isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                message!,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Sleek rounded-pill filling progress indicator shown while the dashboard opens.
class StartupPillLoader extends StatefulWidget {
  final double width;
  final double height;
  final Color trackColor;
  final List<Color> fillColors;

  const StartupPillLoader({
    super.key,
    this.width = 160,
    this.height = 6,
    this.trackColor = const Color(0xFFE2E8F0),
    this.fillColors = const [Color(0xFF7C3AED), Color(0xFFDB0081)],
  });

  @override
  State<StartupPillLoader> createState() => _StartupPillLoaderState();
}

class _StartupPillLoaderState extends State<StartupPillLoader>
    with TickerProviderStateMixin {
  late final AnimationController _fillController;
  late final AnimationController _shimmerController;
  late final Animation<double> _fillAnimation;

  @override
  void initState() {
    super.initState();
    _fillController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..forward();

    _fillAnimation = Tween<double>(begin: 0.08, end: 0.94).animate(
      CurvedAnimation(
        parent: _fillController,
        curve: Curves.easeOutCubic,
      ),
    );

    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _fillController.dispose();
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.height / 2);
    return Semantics(
      label: 'Chargement',
      child: ClipRRect(
        borderRadius: radius,
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: widget.trackColor,
            borderRadius: radius,
          ),
          child: AnimatedBuilder(
            animation: Listenable.merge([_fillAnimation, _shimmerController]),
            builder: (context, _) {
              final fillFraction = _fillAnimation.value.clamp(0.08, 1.0);
              final shimmerShift = _shimmerController.value * 3.3 - 1.0;
              return Align(
                alignment: AlignmentDirectional.centerStart,
                child: FractionallySizedBox(
                  key: const ValueKey('startup_pill_fill'),
                  widthFactor: fillFraction,
                  heightFactor: 1,
                  child: ClipRRect(
                    borderRadius: radius,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: radius,
                            gradient: LinearGradient(colors: widget.fillColors),
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FractionallySizedBox(
                            widthFactor: 0.45,
                            heightFactor: 1,
                            child: FractionalTranslation(
                              translation: Offset(shimmerShift, 0),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.white.withValues(alpha: 0.0),
                                      Colors.white.withValues(alpha: 0.42),
                                      Colors.white.withValues(alpha: 0.0),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
