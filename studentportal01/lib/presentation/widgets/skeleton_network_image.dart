import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// Displays a network image with an immediate animated shimmer skeleton from
/// frame 0 until the decoded raster frame is ready to paint.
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

  @override
  Widget build(BuildContext context) {
    final imageWidget = Image.network(
      imageUrl,
      width: width,
      height: height,
      fit: fit,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          return child;
        }
        return _buildSkeleton();
      },
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) {
          return child;
        }
        return _buildSkeleton();
      },
      errorBuilder: errorBuilder ??
          (context, error, stackTrace) => Container(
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
              ),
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
