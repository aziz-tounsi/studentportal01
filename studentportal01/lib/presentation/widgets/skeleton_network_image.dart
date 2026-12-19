import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// Displays a cached network image with an immediate animated shimmer skeleton
/// from frame 0 and memory-bounded decoding for 60fps scrolling.
class SkeletonNetworkImage extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final double? placeholderWidth;
  final double placeholderHeight;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Color baseColor;
  final Color highlightColor;
  final bool showPlaceholderIcon;
  final double placeholderIconSize;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  const SkeletonNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.placeholderWidth,
    this.placeholderHeight = 180,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.baseColor = const Color(0xFFD1D5DB),
    this.highlightColor = const Color(0xFFF3F4F6),
    this.showPlaceholderIcon = false,
    this.placeholderIconSize = 28,
    this.errorBuilder,
  });

  Widget _buildSkeleton() {
    return Container(
      key: const ValueKey('skeleton_image_placeholder'),
      width: width ?? placeholderWidth ?? double.infinity,
      height: height ?? placeholderHeight,
      decoration: BoxDecoration(color: baseColor, borderRadius: borderRadius),
      child: Shimmer.fromColors(
        baseColor: baseColor,
        highlightColor: highlightColor,
        child: Container(
          width: double.infinity,
          height: double.infinity,
          decoration: BoxDecoration(
            color: baseColor,
            borderRadius: borderRadius,
          ),
          child: showPlaceholderIcon
              ? Center(
                  child: Icon(
                    Icons.image_outlined,
                    size: placeholderIconSize,
                    color: Colors.white.withValues(alpha: 0.75),
                  ),
                )
              : null,
        ),
      ),
    );
  }

  Widget _buildError(BuildContext context, Object error) {
    if (errorBuilder != null) {
      return errorBuilder!(context, error, null);
    }
    return Container(
      width: width ?? double.infinity,
      height: height ?? placeholderHeight * 0.55,
      decoration: BoxDecoration(
        color: Colors.grey[100],
        borderRadius: borderRadius,
      ),
      child: Icon(
        Icons.broken_image_rounded,
        size: 28,
        color: Colors.grey[400],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final hasFiniteW = width != null && width!.isFinite && width! > 0;
    final hasFiniteH = height != null && height!.isFinite && height! > 0;
    // Never constrain both memCacheWidth and memCacheHeight at the same time,
    // or ResizeImage will squash/stretch rectangular images before BoxFit runs.
    final int? memW = hasFiniteW
        ? (width! * dpr).round().clamp(128, 1440)
        : (hasFiniteH ? null : 900);
    final int? memH = (!hasFiniteW && hasFiniteH)
        ? (height! * dpr).round().clamp(128, 1440)
        : null;

    final imageWidget = CachedNetworkImage(
      imageUrl: imageUrl,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memW,
      memCacheHeight: memH,
      fadeInDuration: const Duration(milliseconds: 140),
      placeholder: (_, _) => _buildSkeleton(),
      errorWidget: (ctx, _, err) => _buildError(ctx, err),
    );

    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: imageWidget);
    }
    return imageWidget;
  }
}

/// Shows the ENTIRE image centered with its original proportions
/// ([BoxFit.contain], never cropped, stretched, or distorted) and fills any
/// remaining space (left/right for tall images, top/bottom for wide ones) with
/// an enlarged, blurred copy of the same picture. Works for any dimensions.
class BlurredBackdropNetworkImage extends StatelessWidget {
  final String imageUrl;
  final double height;
  final BorderRadius borderRadius;

  /// Kept for API compatibility; the image is fitted edge-to-edge.
  final EdgeInsetsGeometry contentPadding;
  final bool showPlaceholderIcon;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  const BlurredBackdropNetworkImage({
    super.key,
    required this.imageUrl,
    this.height = 152,
    this.borderRadius = const BorderRadius.all(Radius.circular(15)),
    this.contentPadding = EdgeInsets.zero,
    this.showPlaceholderIcon = true,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    // Constrain ONLY the height when decoding so the original aspect ratio is preserved.
    final memH = (height * dpr).round().clamp(256, 1200);

    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Enlarged, blurred copy of the same image filling the empty sides.
            Positioned.fill(
              child: RepaintBoundary(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: 24,
                    sigmaY: 24,
                    tileMode: TileMode.clamp,
                  ),
                  child: Transform.scale(
                    scale: 1.25,
                    child: CachedNetworkImage(
                      imageUrl: imageUrl,
                      fit: BoxFit.cover,
                      alignment: Alignment.center,
                      memCacheWidth: 160, // single-axis decode keeps aspect ratio
                      fadeInDuration: const Duration(milliseconds: 120),
                      placeholder: (_, _) =>
                          Container(color: const Color(0xFFE5E7EB)),
                      errorWidget: (_, _, _) =>
                          Container(color: const Color(0xFFE5E7EB)),
                    ),
                  ),
                ),
              ),
            ),
            // Gentle scrim so light edges stand out cleanly against the blurred fill.
            Container(color: Colors.black.withValues(alpha: 0.06)),
            // Full original image, centered, proportions preserved, zero crop.
            CachedNetworkImage(
              imageUrl: imageUrl,
              fit: BoxFit.contain,
              alignment: Alignment.center,
              width: double.infinity,
              height: height,
              memCacheHeight: memH,
              fadeInDuration: const Duration(milliseconds: 140),
              placeholder: (_, _) => Shimmer.fromColors(
                baseColor: const Color(0xFFD1D5DB),
                highlightColor: const Color(0xFFF3F4F6),
                child: Container(
                  color: const Color(0xFFD1D5DB),
                  child: showPlaceholderIcon
                      ? Center(
                          child: Icon(
                            Icons.image_outlined,
                            size: 28,
                            color: Colors.white.withValues(alpha: 0.75),
                          ),
                        )
                      : null,
                ),
              ),
              errorWidget: (ctx, _, err) => errorBuilder != null
                  ? errorBuilder!(ctx, err, null)
                  : Center(
                      child: Icon(
                        Icons.broken_image_rounded,
                        size: 28,
                        color: Colors.grey[400],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
