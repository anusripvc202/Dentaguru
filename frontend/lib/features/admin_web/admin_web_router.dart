import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/models/user_session.dart';
import '../../core/services/session_service.dart';
import '../admin/presentation/screens/admin_profile_screen.dart';
import '../admin/presentation/screens/sub_admin_dashboard.dart';
import 'admin_web_session_guard.dart';
import 'presentation/screens/admin_web_login_screen.dart';
import 'presentation/screens/admin_web_shell_screen.dart';

const Set<String> kAdminWebProtectedRoutes = {
  '/admin',
  '/admin/profile',
  '/sub-admin',
};

bool isMainAdminRole(String rawRole) {
  final r = rawRole.trim().toLowerCase();
  return r == 'admin' ||
      r == 'main_admin' ||
      r == 'mainadmin' ||
      r == 'primaryadmin' ||
      r == 'primary_admin' ||
      r == 'superadmin' ||
      r == 'super_admin';
}

bool isSubAdminRole(String rawRole) {
  final r = rawRole.trim().toLowerCase();
  return r == 'sub-admin' ||
      r == 'subadmin' ||
      r == 'sub_admin' ||
      r == 'coordinator';
}

bool isAuthorizedAdminWebRole(String rawRole) =>
    isMainAdminRole(rawRole) || isSubAdminRole(rawRole);

/// Fail-closed route guard exclusively for the GS Health Admin Web Dashboard.
///
/// - Unauthenticated or expired sessions are redirected to `/login`.
/// - Patient, Doctor, and Clinic sessions are strictly rejected to `/login?denied=role`.
/// - Sub-Admins are permitted only on `/sub-admin` (redirected away from `/admin` & `/admin/profile`).
/// - Main Admins are permitted on `/admin`, `/admin/profile`, and `/sub-admin`.
/// - Any unknown or mobile-only path (`/patient`, `/dentist`, `/clinic`) is blocked.
@visibleForTesting
String? evaluateAdminWebRedirect({
  required String path,
  required UserSession? session,
}) {
  final cleanPath = path.trim().isEmpty ? '/' : path.trim();
  final hasValidSession =
      session != null && !session.isExpired && session.token.trim().isNotEmpty;

  if (cleanPath == '/login') {
    if (hasValidSession) {
      if (isMainAdminRole(session.role)) return '/admin';
      if (isSubAdminRole(session.role)) return '/sub-admin';
    }
    return null;
  }

  if (!hasValidSession) {
    return '/login';
  }

  final mainAdmin = isMainAdminRole(session.role);
  final subAdmin = isSubAdminRole(session.role);

  if (!mainAdmin && !subAdmin) {
    // Strictly block Patient, Doctor, Clinic, or unrecognized roles
    return '/login?denied=role';
  }

  if (cleanPath == '/') {
    return mainAdmin ? '/admin' : '/sub-admin';
  }

  if (cleanPath == '/admin' || cleanPath == '/admin/profile') {
    return mainAdmin ? null : '/sub-admin';
  }

  if (cleanPath == '/sub-admin') {
    return (subAdmin || mainAdmin) ? null : '/login?denied=role';
  }

  // Block any mobile-only or unknown route inside the Admin Web build
  return mainAdmin ? '/admin' : '/sub-admin';
}

/// Separate Admin-only GoRouter used exclusively by `main_admin_web.dart`.
/// Never modifies or shares routes with the mobile `appRouter`.
final GoRouter adminWebRouter = GoRouter(
  initialLocation: '/',
  redirect: (context, state) async {
    final path = state.uri.path;
    var session = SessionService().currentSession;
    session ??= await SessionService().restoreAppSession();

    // If a non-admin session is stored in browser storage, clear it cleanly
    if (session != null &&
        session.token.trim().isNotEmpty &&
        !isAuthorizedAdminWebRole(session.role)) {
      await SessionService().clearSession(notifyBackend: false);
      session = null;
      return '/login?denied=role';
    }

    // Proactively hydrate & refresh expiring Admin Web JWTs on browser refresh/bootstrap
    if (session != null) {
      final validated =
          await AdminWebSessionGuard().ensureFreshSessionOnBootstrap(session);
      if (validated == null) {
        return path == '/login' ? null : '/login?expired=1';
      }
      session = validated;
    }

    return evaluateAdminWebRedirect(path: path, session: session);
  },
  routes: [
    GoRoute(
      path: '/',
      builder: (context, state) => const _AdminWebSessionBootstrapScreen(),
    ),
    GoRoute(
      path: '/login',
      builder: (context, state) {
        final denied = state.uri.queryParameters['denied'] == 'role';
        final expired = state.uri.queryParameters['expired'] == '1';
        return AdminWebLoginScreen(
          accessDeniedNotice: denied,
          sessionExpiredNotice: expired,
        );
      },
    ),
    GoRoute(
      path: '/admin',
      builder: (context, state) {
        final tab = int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
        return AdminWebShellScreen(initialTab: tab);
      },
    ),
    GoRoute(
      path: '/admin/profile',
      builder: (context, state) => const _DesktopCenteredPageFrame(
        child: AdminProfileScreen(),
      ),
    ),
    GoRoute(
      path: '/sub-admin',
      builder: (context, state) => const _DesktopCenteredPageFrame(
        maxWidth: 1600,
        child: SubAdminDashboardScreen(),
      ),
    ),
  ],
  errorBuilder: (context, state) => const AdminWebLoginScreen(),
);

class _AdminWebSessionBootstrapScreen extends StatelessWidget {
  const _AdminWebSessionBootstrapScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFFF1F5F9),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 14),
            Text(
              'Loading GS Health Admin Portal...',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Color(0xFF0B2B5C)),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopCenteredPageFrame extends StatelessWidget {
  final Widget child;
  final double maxWidth;

  const _DesktopCenteredPageFrame({
    required this.child,
    this.maxWidth = 1280,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF1F5F9),
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: child,
      ),
    );
  }
}
