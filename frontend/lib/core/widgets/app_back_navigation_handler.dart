import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';

/// Shows a confirmation dialog before exiting the application from a root dashboard.
/// Returns `true` only when the user explicitly confirms exit.
Future<bool> showExitAppConfirmationDialog(BuildContext context) async {
  if (!context.mounted) return false;
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      key: const Key('exit_app_confirmation_dialog'),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Exit GS HEALTH?',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: AppTheme.gsNavy,
        ),
      ),
      content: const Text(
        'Are you sure you want to exit the app?',
        style: TextStyle(
          fontSize: 14,
          color: Color(0xFF475569),
          height: 1.4,
        ),
      ),
      actions: [
        TextButton(
          key: const Key('exit_app_cancel_button'),
          onPressed: () => Navigator.of(dialogCtx).pop(false),
          child: const Text(
            'Cancel',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: Color(0xFF64748B),
            ),
          ),
        ),
        ElevatedButton(
          key: const Key('exit_app_confirm_button'),
          onPressed: () => Navigator.of(dialogCtx).pop(true),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.gsNavy,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text(
            'Exit',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return result == true;
}

/// Unified Android system back handler for root role dashboards (Patient, Doctor,
/// Clinic, Admin, and Sub-Admin).
///
/// Priority order on back press:
/// 1. If a drawer attached to [scaffoldKey] is open, close it first.
/// 2. If a nested/modal route on the Navigator stack can pop (dialog, bottom sheet,
///    detail page, or form), pop it first without closing the app.
/// 3. If [onBackPressed] returns `true` (for example returning from a non-home tab
///    to the previous or home tab), consume the back event and stay in the app.
/// 4. Otherwise (at the root home tab with no open overlays), show an exit
///    confirmation dialog before closing the app (skipped on Web).
class RootBackNavigationScope extends StatefulWidget {
  final Widget child;
  final GlobalKey<ScaffoldState>? scaffoldKey;
  final bool Function()? onBackPressed;
  final VoidCallback? onExitConfirmed;

  const RootBackNavigationScope({
    super.key,
    required this.child,
    this.scaffoldKey,
    this.onBackPressed,
    this.onExitConfirmed,
  });

  @override
  State<RootBackNavigationScope> createState() => _RootBackNavigationScopeState();
}

class _RootBackNavigationScopeState extends State<RootBackNavigationScope> {
  bool _isConfirmingExit = false;

  Future<void> _handleBackPress() async {
    if (!mounted) return;

    // 1. Close an open navigation Drawer first.
    final scaffoldState = widget.scaffoldKey?.currentState;
    if (scaffoldState != null && scaffoldState.isDrawerOpen) {
      scaffoldState.closeDrawer();
      return;
    }
    if (scaffoldState != null && scaffoldState.isEndDrawerOpen) {
      scaffoldState.closeEndDrawer();
      return;
    }

    // 2. Pop any open dialog, bottom sheet, or pushed route above this dashboard.
    final navigator = Navigator.maybeOf(context);
    if (navigator != null && navigator.canPop()) {
      await navigator.maybePop();
      return;
    }

    // 3. Let the dashboard handle in-place tab navigation (e.g., return to Home/Overview).
    if (widget.onBackPressed != null && widget.onBackPressed!()) {
      return;
    }

    // 4. At the root dashboard with no open overlay: avoid exit dialog on Web.
    if (kIsWeb && widget.onExitConfirmed == null) {
      return;
    }
    if (_isConfirmingExit) return;
    _isConfirmingExit = true;
    try {
      final shouldExit = await showExitAppConfirmationDialog(context);
      if (!shouldExit || !mounted) return;
      if (widget.onExitConfirmed != null) {
        widget.onExitConfirmed!();
      } else {
        await SystemNavigator.pop();
      }
    } finally {
      _isConfirmingExit = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackPress();
      },
      child: widget.child,
    );
  }
}
