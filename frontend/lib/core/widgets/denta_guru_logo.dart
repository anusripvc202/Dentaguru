import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../constants/gs_health_brand_assets.dart';
import '../theme/app_theme.dart';

final Uint8List _kGsLogoLightBytes = base64Decode(kGsHealthLogoBase64);
final Uint8List _kGsLogoDarkBytes = base64Decode(kGsHealthLogoDarkBgBase64);
final Uint8List _kGsIconLightBytes = base64Decode(kGsHealthAppIconBase64);
final Uint8List _kGsIconDarkBytes = base64Decode(kGsHealthAppIconDarkBgBase64);

Widget _buildGsFullLogoImage({
  required double height,
  required BoxFit fit,
  required Alignment alignment,
  required bool useDarkSurface,
}) {
  final Uint8List bytes = useDarkSurface ? _kGsLogoDarkBytes : _kGsLogoLightBytes;
  final String assetPath = useDarkSurface
      ? 'assets/gs_health_full_logo_dark.png'
      : 'assets/gs_health_full_logo.png';
  try {
    return Image.memory(
      bytes,
      height: height,
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.high,
      isAntiAlias: true,
      errorBuilder: (_, __, ___) => Image.asset(
        assetPath,
        height: height,
        fit: fit,
        alignment: alignment,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
      ),
    );
  } catch (_) {
    return Image.asset(
      assetPath,
      height: height,
      fit: fit,
      alignment: alignment,
      filterQuality: FilterQuality.high,
      isAntiAlias: true,
    );
  }
}

/// Computes a responsive logo height that preserves exact brand proportions
/// while scaling cleanly across mobile, tablet, and desktop/web viewports.
double resolveResponsiveGsLogoHeight(BuildContext context, double baseHeight) {
  final screenWidth = MediaQuery.maybeOf(context)?.size.width ?? 390.0;
  final double multiplier;
  if (screenWidth >= 1024) {
    multiplier = 1.18;
  } else if (screenWidth >= 600) {
    multiplier = 1.10;
  } else {
    multiplier = 1.0;
  }
  return (baseHeight * multiplier).roundToDouble();
}

/// Official GS HEALTH Brand Logo Widget
/// Displays ONLY the crisp, high-resolution transparent logo image centered cleanly
/// on both light and dark surfaces (no duplicate adjacent text).
class GsHealthLogo extends StatelessWidget {
  final double height;
  final BoxFit fit;
  final Alignment alignment;
  final bool darkBg;
  final bool responsive;
  final VoidCallback? onTap;

  const GsHealthLogo({
    super.key,
    this.height = 64.0,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.darkBg = false,
    this.responsive = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool useDarkSurface =
        darkBg || Theme.of(context).brightness == Brightness.dark;
    // Keep logo large enough so separated "G" and "S", "HEALTH", and tagline stay crisp & legible.
    final double baseHeight = height < 52.0 ? 52.0 : height;
    final double effectiveHeight = responsive
        ? resolveResponsiveGsLogoHeight(context, baseHeight)
        : baseHeight;

    final logoImage = Align(
      alignment: alignment,
      widthFactor: 1.0,
      child: _buildGsFullLogoImage(
        height: effectiveHeight,
        fit: fit,
        alignment: Alignment.center,
        useDarkSurface: useDarkSurface,
      ),
    );

    if (onTap != null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: onTap,
          child: logoImage,
        ),
      );
    }

    return logoImage;
  }
}

class DentaGuruLogo extends StatelessWidget {
  final double height;
  final BoxFit fit;
  final Alignment alignment;
  final bool darkBg;
  final VoidCallback? onTap;

  const DentaGuruLogo({
    super.key,
    this.height = 52.0,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.darkBg = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bool useDarkSurface =
        darkBg || Theme.of(context).brightness == Brightness.dark;
    final double effectiveHeight = height < 44.0 ? 44.0 : height;
    final logoImage = _buildGsFullLogoImage(
      height: effectiveHeight,
      fit: fit,
      alignment: alignment,
      useDarkSurface: useDarkSurface,
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: onTap ?? () {
          try {
            context.go('/auth');
          } catch (_) {}
        },
        child: logoImage,
      ),
    );
  }
}

/// Standalone emblem icon for animated splash, gates and headers
class DentaGuruToothIcon extends StatelessWidget {
  final double size;
  final Color? fallbackColor;
  final bool darkBg;

  const DentaGuruToothIcon({
    super.key,
    this.size = 48.0,
    this.fallbackColor,
    this.darkBg = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool useDarkSurface =
        darkBg || Theme.of(context).brightness == Brightness.dark;
    final Uint8List bytes = useDarkSurface ? _kGsIconDarkBytes : _kGsIconLightBytes;

    try {
      return Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        isAntiAlias: true,
        errorBuilder: (context, error, stackTrace) =>
            _buildFallback(context, useDarkSurface),
      );
    } catch (_) {
      return _buildFallback(context, useDarkSurface);
    }
  }

  Widget _buildFallback(BuildContext context, bool useDarkSurface) {
    final String primaryAsset =
        useDarkSurface ? 'assets/app_icon_dark.png' : 'assets/app_icon.png';
    return Image.asset(
      primaryAsset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) {
        return Image.asset(
          'assets/dentaguru_tooth_icon_transparent.png',
          width: size,
          height: size,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => Image.asset(
            useDarkSurface
                ? 'assets/gs_health_full_logo_dark.png'
                : 'assets/gs_health_full_logo.png',
            width: size,
            height: size,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Icon(
              Icons.medical_services_rounded,
              size: size,
              color: fallbackColor ?? AppTheme.gsRed,
            ),
          ),
        );
      },
    );
  }
}
