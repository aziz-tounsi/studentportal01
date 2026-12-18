import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Platform-adaptive frosted glass & blur performance policy.
///
/// iOS/macOS use hardware Metal blur cleanly with low overhead.
/// On Android (especially Skia/OpenGL devices), stacking dozens of live
/// `BackdropFilter` readbacks inside scrollables, closed drawers, or every
/// animated frame drops frames significantly. Keeping expensive live blurs on
/// iOS while rendering a crisp, multi-stop semi-translucent specular glass
/// surface on Android delivers 60fps navigation and scrolling without losing
/// the layered iOS glass look.
class GlassEffectHelper {
  GlassEffectHelper._();

  static bool get supportsExpensiveLiveBlur {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  /// Wraps [child] in a `BackdropFilter` only on platforms where live
  /// multi-pass readback is fast (`supportsExpensiveLiveBlur`) AND [sigma] > 0.25.
  /// On Android/other platforms, falls back cleanly to a zero-readback widget
  /// (usually backed by an opaque/translucent gradient surface).
  static Widget adaptiveBlur({
    required double sigmaX,
    required double sigmaY,
    required Widget child,
    bool forceOnAndroid = false,
  }) {
    if (sigmaX <= 0.25 && sigmaY <= 0.25) {
      return child;
    }
    if (!forceOnAndroid && !supportsExpensiveLiveBlur) {
      return child;
    }
    return BackdropFilter(
      filter: ImageFilter.blur(
        sigmaX: sigmaX,
        sigmaY: sigmaY,
        tileMode: TileMode.clamp,
      ),
      child: child,
    );
  }

  /// Wraps [child] in `ImageFiltered` blur only when [sigma] > 0.25 (never
  /// allocating an offscreen `saveLayer` for sigma == 0) and skips mid-flight
  /// motion blur on Android where multi-frame gaussian offscreen passes stall frames.
  static Widget adaptiveMotionBlur({
    required double sigma,
    required Widget child,
    bool enableOnAndroid = false,
  }) {
    if (sigma <= 0.25) return child;
    if (!enableOnAndroid && !supportsExpensiveLiveBlur) {
      return child;
    }
    return ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    );
  }
}

/// Reusable adaptive frosted surface: real `BackdropFilter` on iOS/macOS and
/// zero-readback translucent specular glass on Android.
class AdaptiveGlassContainer extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final double blurSigma;
  final Color tintColor;
  final Color? secondaryTintColor;
  final BoxBorder? border;
  final List<BoxShadow>? boxShadow;
  final EdgeInsetsGeometry? padding;
  final bool forceBlurOnAndroid;

  const AdaptiveGlassContainer({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(24)),
    this.blurSigma = 20.0,
    this.tintColor = const Color(0xCCFFFFFF),
    this.secondaryTintColor,
    this.border,
    this.boxShadow,
    this.padding,
    this.forceBlurOnAndroid = false,
  });

  @override
  Widget build(BuildContext context) {
    final useLiveBlur =
        (forceBlurOnAndroid || GlassEffectHelper.supportsExpensiveLiveBlur) &&
        blurSigma > 0.25;

    final effectiveTint = useLiveBlur
        ? tintColor
        : tintColor.withValues(
            alpha: (tintColor.a + 0.14).clamp(0.0, 0.96),
          );

    final innerDecoration = BoxDecoration(
      borderRadius: borderRadius,
      border: border,
      color: secondaryTintColor == null ? effectiveTint : null,
      gradient: secondaryTintColor != null
          ? LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                effectiveTint,
                useLiveBlur
                    ? secondaryTintColor!
                    : secondaryTintColor!.withValues(
                        alpha: (secondaryTintColor!.a + 0.16).clamp(0.0, 0.92),
                      ),
              ],
            )
          : null,
    );

    final body = Container(
      padding: padding,
      decoration: innerDecoration,
      child: child,
    );

    final clipped = ClipRRect(
      borderRadius: borderRadius,
      child: useLiveBlur
          ? BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: blurSigma,
                sigmaY: blurSigma,
                tileMode: TileMode.clamp,
              ),
              child: body,
            )
          : body,
    );

    if (boxShadow == null || boxShadow!.isEmpty) {
      return clipped;
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: boxShadow,
      ),
      child: clipped,
    );
  }
}
