import 'package:flutter/material.dart';

/// Sleek rounded-pill filling progress indicator shown while the console opens.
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
    this.fillColors = const [Color(0xFF7C3AED), Color(0xFFFF1F5A)],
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
      label: 'Loading',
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
