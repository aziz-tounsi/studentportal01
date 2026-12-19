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
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: borderRadius,
      ),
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
    final memW = (width != null && width!.isFinite && width! > 0)
        ? (width! * dpr).round().clamp(64, 1440)
        : 900;
    final memH = (height != null && height!.isFinite && height! > 0)
        ? (height! * dpr).round().clamp(64, 1440)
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
      return ClipRRect(
        borderRadius: borderRadius!,
        child: imageWidget,
      );
    }
    return imageWidget;
  }
}

/// Renders the entire image with [BoxFit.contain] (scaled down to fit cleanly
/// inside [height] without cropping any part of its content) while filling any
/// surrounding space with a smooth, GPU-cached blur of the same picture.
class BlurredBackdropNetworkImage extends StatelessWidget {
  final String imageUrl;
  final double height;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry contentPadding;
  final bool showPlaceholderIcon;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  const BlurredBackdropNetworkImage({
    super.key,
    required this.imageUrl,
    this.height = 152,
    this.borderRadius = const BorderRadius.all(Radius.circular(15)),
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    this.showPlaceholderIcon = true,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Low-res decoded backdrop blurred once inside RepaintBoundary for 60fps scroll
            RepaintBoundary(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 22,
                  sigmaY: 22,
                  tileMode: TileMode.clamp,
                ),
                child: Transform.scale(
                  scale: 1.08,
                  child: CachedNetworkImage(
                    imageUrl: imageUrl,
                    fit: BoxFit.cover,
                    memCacheWidth: 96,
                    memCacheHeight: 96,
                    fadeInDuration: const Duration(milliseconds: 120),
                    placeholder: (_, _) => const SizedBox.shrink(),
                    errorWidget: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            // Subtle scrim so foreground image edges stand out cleanly
            Container(color: Colors.black.withValues(alpha: 0.14)),
            // Uncropped contained image showing 100% of its content
            Padding(
              padding: contentPadding,
              child: Center(
                child: SkeletonNetworkImage(
                  imageUrl: imageUrl,
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: height,
                  placeholderHeight: height,
                  borderRadius: BorderRadius.circular(10),
                  showPlaceholderIcon: showPlaceholderIcon,
                  errorBuilder: errorBuilder,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
