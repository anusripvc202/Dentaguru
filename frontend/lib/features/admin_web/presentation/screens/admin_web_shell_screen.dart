import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/api_constants.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../admin/presentation/screens/admin_dashboard.dart';
import '../../admin_web_portal_scope.dart';
import '../../admin_web_session_guard.dart';

/// GS HEALTH — Dedicated Laptop / Desktop / Tablet Shell for the Admin Web Portal
///
/// Hosts the existing `AdminDashboardScreen` inside `AdminWebPortalScope` across
/// desktop (1366px, 1440px, 1920px) and tablet (768px) viewports with zero mobile
/// phone bezel and a balanced max-width container (`1600px`) on ultra-wide monitors.
/// Also listens for Admin Web token-expiry / remote-revocation events and redirects
/// cleanly to `/login?expired=1` without leaving stale sessions trapped on `/admin`.
class AdminWebShellScreen extends StatefulWidget {
  final int initialTab;

  const AdminWebShellScreen({
    super.key,
    this.initialTab = 0,
  });

  @override
  State<AdminWebShellScreen> createState() => _AdminWebShellScreenState();
}

class _AdminWebShellScreenState extends State<AdminWebShellScreen> {
  bool _redirectingToLogin = false;

  @override
  void initState() {
    super.initState();
    AdminWebSessionGuard()
        .sessionExpiredNotice
        .addListener(_handleSessionInvalidated);
    SessionService()
        .remoteRevocationMessage
        .addListener(_handleSessionInvalidated);
  }

  @override
  void dispose() {
    AdminWebSessionGuard()
        .sessionExpiredNotice
        .removeListener(_handleSessionInvalidated);
    SessionService()
        .remoteRevocationMessage
        .removeListener(_handleSessionInvalidated);
    super.dispose();
  }

  void _handleSessionInvalidated() {
    if (!mounted || _redirectingToLogin) return;
    final guardMsg = AdminWebSessionGuard().sessionExpiredNotice.value;
    final revMsg = SessionService().remoteRevocationMessage.value;
    if ((guardMsg == null || guardMsg.trim().isEmpty) &&
        (revMsg == null || revMsg.trim().isEmpty)) {
      return;
    }
    _redirectingToLogin = true;
    if (revMsg != null && revMsg.trim().isNotEmpty) {
      SessionService().acknowledgeRemoteRevocation();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go('/login?expired=1');
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    const isStaging = ApiConstants.isStagingFlavorBuild;

    return AdminWebPortalScope(
      child: Container(
        key: const Key('admin_web_desktop_shell'),
        color: const Color(0xFFE2E8F0),
        child: Column(
          children: [
            if (isStaging)
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
                color: AppTheme.gsNavy,
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.science_outlined,
                        size: 14, color: Color(0xFF93C5FD)),
                    SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'GS HEALTH ADMIN WEB — STAGING ENVIRONMENT',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          letterSpacing: 0.7,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isUltraWide = constraints.maxWidth > 1600;
                  final child =
                      AdminDashboardScreen(initialTab: widget.initialTab);
                  if (!isUltraWide) {
                    return child;
                  }
                  return Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 1600),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF4F7FB),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 28,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: child,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
