import 'package:flutter/material.dart';

/// Marks widgets mounted exclusively inside the separate GS Health Admin Web Portal
/// (`lib/main_admin_web.dart` / `AdminWebShellScreen`).
///
/// Guarantees 100% isolation: `AdminWebPortalScope.isActive(context)` always returns
/// `false` inside the mobile application (`lib/main.dart`), preserving all existing
/// mobile layouts, padding, typography, and workflows completely untouched.
class AdminWebPortalScope extends InheritedWidget {
  final bool enabled;

  const AdminWebPortalScope({
    super.key,
    this.enabled = true,
    required super.child,
  });

  static bool isActive(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AdminWebPortalScope>();
    return scope?.enabled ?? false;
  }

  @override
  bool updateShouldNotify(AdminWebPortalScope oldWidget) => enabled != oldWidget.enabled;
}
