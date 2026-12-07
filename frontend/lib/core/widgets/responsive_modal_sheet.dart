import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Computes safe bottom padding for any modal bottom sheet so action buttons and
/// form inputs stay cleanly above BOTH:
/// - Android 3-button / gesture system navigation bars (`viewPadding.bottom`)
/// - On-screen software keyboards (`viewInsets.bottom`)
/// without double-counting when the keyboard is open.
double responsiveSheetBottomPadding(
  BuildContext context, {
  double extra = 20.0,
}) {
  final mq = MediaQuery.of(context);
  final double systemBottom = math.max(
    mq.viewPadding.bottom,
    mq.padding.bottom,
  );
  final double keyboardBottom = mq.viewInsets.bottom;
  return math.max(systemBottom, keyboardBottom) + extra;
}

/// Computes the maximum safe height for a modal bottom sheet so it stays cleanly
/// below the top status bar / camera cutout and never overflows small screens.
double responsiveSheetMaxHeight(
  BuildContext context, {
  double factor = 0.90,
}) {
  final mq = MediaQuery.of(context);
  final double topInset = math.max(mq.viewPadding.top, mq.padding.top);
  final double available = math.max(240.0, mq.size.height - topInset);
  return (available * factor).clamp(240.0, available);
}

/// Reusable, edge-to-edge safe modal bottom sheet wrapper used across GS Health.
///
/// Guarantees:
/// - Respects Android 3-button navigation bar, gesture indicator, and keyboard insets.
/// - Constrains height within available viewport (never clipped at top or bottom).
/// - Scrolls cleanly when content exceeds available vertical space.
/// - Keeps consistent light-surface contrast even when OS dark mode is active.
class ResponsiveBottomSheetContainer extends StatelessWidget {
  final Widget child;
  final Widget? header;
  final Widget? footer;
  final double maxHeightFactor;
  final EdgeInsetsGeometry contentPadding;
  final double extraBottomPadding;
  final Color backgroundColor;
  final double topRadius;
  final bool scrollable;
  final bool enforceLightTheme;

  const ResponsiveBottomSheetContainer({
    super.key,
    required this.child,
    this.header,
    this.footer,
    this.maxHeightFactor = 0.90,
    this.contentPadding = const EdgeInsets.fromLTRB(20, 16, 20, 0),
    this.extraBottomPadding = 20.0,
    this.backgroundColor = Colors.white,
    this.topRadius = 24.0,
    this.scrollable = true,
    this.enforceLightTheme = true,
  });

  @override
  Widget build(BuildContext context) {
    final double maxHeight = responsiveSheetMaxHeight(
      context,
      factor: maxHeightFactor,
    );
    final double bottomPad = responsiveSheetBottomPadding(
      context,
      extra: extraBottomPadding,
    );

    final Widget bodyContent = scrollable
        ? Flexible(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: child,
            ),
          )
        : Flexible(child: child);

    final Widget sheet = ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.vertical(top: Radius.circular(topRadius)),
        ),
        padding: EdgeInsets.only(bottom: bottomPad),
        child: Padding(
          padding: contentPadding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header != null) header!,
              bodyContent,
              if (footer != null) footer!,
            ],
          ),
        ),
      ),
    );

    if (!enforceLightTheme) return sheet;
    return Theme(
      data: AppTheme.lightTheme,
      child: sheet,
    );
  }
}
