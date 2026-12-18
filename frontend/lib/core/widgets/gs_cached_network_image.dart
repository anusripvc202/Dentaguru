import 'package:flutter/material.dart';

/// Shared image cache helper for GS Health (Phase C).
///
/// Configures bounded Flutter memory cache limits and provides explicit URL
/// cache eviction whenever a doctor, clinic, or patient updates a photo.
class GsImageCacheManager {
  GsImageCacheManager._();

  static const int maxCachedImages = 200;
  static const int maxCacheBytes = 64 * 1024 * 1024; // 64 MB

  @visibleForTesting
  static void Function(String url)? debugEvictUrlOverride;

  /// Configures Flutter's global image cache to keep scrolled thumbnails & avatars
  /// in memory without unbounded RAM growth.
  static void configureGlobalImageCache() {
    try {
      final cache = PaintingBinding.instance.imageCache;
      cache.maximumSize = maxCachedImages;
      cache.maximumSizeBytes = maxCacheBytes;
    } catch (_) {
      // Safe no-op in headless environments without a painting binding
    }
  }

  /// Evicts a specific image URL (both full-size and common thumbnail resize keys)
  /// so newly uploaded profile/cover photos appear immediately without stale cache.
  static void evictImageUrl(String? rawUrl) {
    final url = (rawUrl ?? '').trim();
    if (url.isEmpty) return;
    debugEvictUrlOverride?.call(url);
    try {
      final cache = PaintingBinding.instance.imageCache;
      final base = NetworkImage(url);
      cache.evict(base);
      for (final dim in const [120, 160, 200, 240, 320, 640, 800]) {
        cache.evict(ResizeImage(base, width: dim));
        cache.evict(ResizeImage(base, height: dim));
        cache.evict(ResizeImage(base, width: dim, height: dim));
      }
    } catch (_) {}
  }
}

/// Memory-efficient cached network image widget with decoded thumbnail sizing,
/// `gaplessPlayback` (prevents flicker/re-download on rebuild), loading
/// placeholder, and graceful error fallback — zero extra third-party dependencies.
class GsCachedNetworkImage extends StatelessWidget {
  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int? cacheWidth;
  final int? cacheHeight;
  final Widget? placeholder;
  final Widget? errorWidget;
  final Map<String, String>? headers;

  const GsCachedNetworkImage({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.cacheHeight,
    this.placeholder,
    this.errorWidget,
    this.headers,
  });

  int? _resolveCacheDim(int? explicit, double? logicalSize) {
    if (explicit != null && explicit > 0) return explicit;
    if (logicalSize != null && logicalSize.isFinite && logicalSize > 0) {
      return (logicalSize * 2).round().clamp(64, 1200);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final cleanUrl = imageUrl.trim();
    if (cleanUrl.isEmpty) {
      return errorWidget ?? SizedBox(width: width, height: height);
    }

    final targetCacheW = _resolveCacheDim(cacheWidth, width);
    final targetCacheH = _resolveCacheDim(cacheHeight, height);

    return Image.network(
      cleanUrl,
      headers: headers,
      width: width,
      height: height,
      fit: fit,
      cacheWidth: targetCacheW,
      cacheHeight: targetCacheH,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      loadingBuilder: (context, child, loadingProgress) {
        if (loadingProgress == null) return child;
        return placeholder ??
            Container(
              width: width,
              height: height,
              color: const Color(0xFFF1F5F9),
              alignment: Alignment.center,
              child: const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 1.8),
              ),
            );
      },
      errorBuilder: (_, __, ___) =>
          errorWidget ??
          Container(
            width: width,
            height: height,
            color: const Color(0xFFF1F5F9),
            alignment: Alignment.center,
            child: const Icon(Icons.broken_image_outlined, size: 18, color: Color(0xFF94A3B8)),
          ),
    );
  }
}
