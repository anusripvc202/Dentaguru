import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/routes/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/services/firebase_service.dart';
import 'core/services/patient_problem_service.dart';
import 'core/services/session_service.dart';
import 'core/services/supabase_service.dart';
import 'core/services/analytics_service.dart';
import 'core/widgets/gs_cached_network_image.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GsImageCacheManager.configureGlobalImageCache();

  try {
    await SupabaseService.initialize();
  } catch (e) {
    debugPrint('⚠️ Supabase initialization warning: $e');
  }

  try {
    await FirebaseService.initialize();
  } catch (e) {
    debugPrint('⚠️ Firebase initialization warning: $e');
  }

  try {
    await AnalyticsService.logAppOpen();
  } catch (e) {
    debugPrint('⚠️ Analytics initialization warning: $e');
  }

  // Provide a graceful, brand-consistent fallback widget in release builds
  // instead of a raw red error screen if an unexpected widget build error occurs.
  if (!kDebugMode) {
    ErrorWidget.builder = (FlutterErrorDetails details) {
      return const Material(
        color: Color(0xFFF8FAFC),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, size: 42, color: Color(0xFF012A58)),
                SizedBox(height: 12),
                Text(
                  'Something went wrong',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Please go back or restart this screen to continue.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ],
            ),
          ),
        ),
      );
    };
  }

  runApp(
    const ProviderScope(
      child: DentaGuruApp(),
    ),
  );
}

class DentaGuruApp extends StatefulWidget {
  const DentaGuruApp({super.key});

  @override
  State<DentaGuruApp> createState() => _DentaGuruAppState();
}

class _DentaGuruAppState extends State<DentaGuruApp>
    with WidgetsBindingObserver {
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
      unawaited(_handleAppResumeNotifications());
    }
  }

  Future<void> _handleAppResumeNotifications() async {
    final session = await SessionService().ensureAuthenticatedSession();
    if (session != null && !session.isExpired && session.token.trim().isNotEmpty) {
      final roleLower = session.role.trim().toLowerCase();
      final isSubAdmin = roleLower.contains('sub-admin') ||
          roleLower.contains('subadmin') ||
          roleLower.contains('sub_admin') ||
          roleLower.contains('coordinator');
      if (!isSubAdmin) {
        await SessionService().bindRealtimeSession(session);
      }
      final notifRole = roleLower.contains('patient')
          ? 'Patient'
          : (roleLower.contains('dentist') || roleLower.contains('doctor')
              ? 'Dentist'
              : (roleLower.contains('clinic') ? 'Clinic' : 'Admin'));
      // Reconcile notifications & OS app icon badge whenever app resumes from background
      await PatientProblemService().syncNotificationsFromApi(
        role: notifRole,
        userId: session.userId,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'GS HEALTH | Healthcare Platform',
      debugShowCheckedModeBanner: false,

      // Themes configurations (GS Health brand UI is light-surface; keep light theme consistent across OS dark/light modes)
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: ThemeMode.light,

      // Router configuration
      routerConfig: appRouter,

      // Mobile Device Frame Wrapper for Web / Chrome (Neat Mobile App Aesthetics)
      builder: (context, child) {
        final screenWidth = MediaQuery.of(context).size.width;

        // Only wrap inside the desktop mobile-preview frame on Web (>550px).
        // Native Android tablets, foldables, landscape phones, and iPads use full screen.
        if (kIsWeb && screenWidth > 550) {
          return Scaffold(
            backgroundColor: const Color(0xFF0F172A),
            body: Center(
              child: Container(
                width: 420,
                height: (MediaQuery.of(context).size.height - 24).clamp(520.0, 870.0),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(44),
                  border: Border.all(color: const Color(0xFF1E293B), width: 10),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.6),
                      blurRadius: 40,
                      spreadRadius: 8,
                      offset: const Offset(0, 15),
                    ),
                    BoxShadow(
                      color: const Color(0xFF012A58).withValues(alpha: 0.30),
                      blurRadius: 60,
                      spreadRadius: -10,
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    // Flagship Phone Dynamic Island / Notch Bar
                    Container(
                      height: 32,
                      color: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            '9:41',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                          ),
                          Container(
                            width: 110,
                            height: 18,
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          const Row(
                            children: [
                              Icon(Icons.wifi_rounded, size: 13, color: Color(0xFF0F172A)),
                              SizedBox(width: 4),
                              Icon(Icons.battery_5_bar_rounded, size: 14, color: Color(0xFF0F172A)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Main App Content Window
                    Expanded(child: child ?? const SizedBox()),
                  ],
                ),
              ),
            ),
          );
        }
        return child ?? const SizedBox();
      },
    );
  }
}
