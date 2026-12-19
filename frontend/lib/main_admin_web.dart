import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/services/patient_problem_service.dart';
import 'core/services/session_service.dart';
import 'core/services/supabase_service.dart';
import 'core/theme/app_theme.dart';
import 'features/admin_web/admin_web_metrics_service.dart';
import 'features/admin_web/admin_web_portal_scope.dart';
import 'features/admin_web/admin_web_router.dart';
import 'features/admin_web/admin_web_session_guard.dart';

/// GS HEALTH — Dedicated Admin Web Dashboard Entry Point (Laptop / Desktop / Tablet)
///
/// Built and served independently from the mobile app (`lib/main.dart`):
///   flutter run -d chrome -t lib/main_admin_web.dart
///   flutter build web -t lib/main_admin_web.dart --output=build/admin_web
///
/// Key differences from mobile `lib/main.dart`:
/// - Full-viewport responsive desktop & tablet canvas (NO 420px phone bezel).
/// - Strict Admin / Sub-Admin-only routing via `adminWebRouter`.
/// - Reuses Supabase Edge Functions, JWT sessions, and Supabase PostgreSQL/Realtime
///   exclusively without any separate Express backend or `service_role` key.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await SupabaseService.initialize();
  } catch (e) {
    debugPrint('⚠️ Admin Web Supabase initialization warning: $e');
  }

  runApp(
    const ProviderScope(
      child: AdminWebApp(),
    ),
  );
}

class AdminWebApp extends StatefulWidget {
  const AdminWebApp({super.key});

  @override
  State<AdminWebApp> createState() => _AdminWebAppState();
}

class _AdminWebAppState extends State<AdminWebApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(AdminWebSessionGuard().handleResumeRefresh().then((session) {
        if (session != null &&
            session.token.trim().isNotEmpty &&
            isAuthorizedAdminWebRole(session.role)) {
          if (isMainAdminRole(session.role)) {
            unawaited(SessionService().bindRealtimeSession(session));
          }
          AdminWebMetricsService().scheduleDebouncedRefresh(
            delay: const Duration(milliseconds: 250),
            force: true,
          );
          unawaited(PatientProblemService().syncNotificationsFromApi());
        }
      }));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AdminWebPortalScope(
      child: MaterialApp.router(
        title: 'GS HEALTH | Admin Web Console',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.light,
        routerConfig: adminWebRouter,
      ),
    );
  }
}
