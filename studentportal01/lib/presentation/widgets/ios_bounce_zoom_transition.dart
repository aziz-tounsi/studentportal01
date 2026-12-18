import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'adaptive_glass.dart';

/// Standard iOS bounce zoom transition with motion flight blur in the middle of the distance.
/// When opening: zooms in with bounce (easeOutBack), passes through flight blur in the middle.
/// When closing (zooming out): zooms out with bounce (easeInBack), gets blurred in the middle of the distance.
Widget buildIosBounceZoomTransition({
  required BuildContext context,
  required Animation<double> animation,
  required Widget child,
  double backdropSigma = 12.0,
  double maxFlightBlur = 12.0,
}) {
  final scaleAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
    CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInBack,
    ),
  );

  return AnimatedBuilder(
    animation: animation,
    child: child,
    builder: (context, cachedChild) {
      final v = animation.value.clamp(0.0, 1.0);
      final flightBlur = math.sin(v * math.pi) * maxFlightBlur;
      final currentBackdrop = backdropSigma * v;

      Widget content = ScaleTransition(
        scale: scaleAnimation,
        child: cachedChild,
      );

      content = GlassEffectHelper.adaptiveMotionBlur(
        sigma: flightBlur,
        child: content,
      );

      content = GlassEffectHelper.adaptiveBlur(
        sigmaX: currentBackdrop,
        sigmaY: currentBackdrop,
        child: content,
      );

      return content;
    },
  );
}
