import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_admin_overview.dart';
import 'package:dentaguru/features/admin_web/admin_web_metrics_service.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/admin_web_session_guard.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_overview_panel.dart';

void main() {
  setUp(() {
    AdminWebMetricsService.debugFetchMetricsOverride = null;
    AdminWebMetricsService().reset(notify: false);
    AdminWebSessionGuard().resetForTest();
    ApiService().setAuthToken('eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImFkbWluLTEiLCJyb2xlIjoiQURNSU4iLCJleHAiOjQxMDI0NDQ4MDB9.sig');
  });

  tearDown(() {
    AdminWebMetricsService.debugFetchMetricsOverride = null;
    AdminWebMetricsService().reset(notify: false);
    AdminWebSessionGuard().resetForTest();
  });

  AdminQuickActionData dummyAction(String id) => AdminQuickActionData(
        id: id,
        label: id,
        icon: Icons.star_border,
        onTap: () {},
      );

  Widget wrapPanel({
    required List<AdminStatCardData> stats,
    required bool isLoading,
    String? errorMessage,
    VoidCallback? onRetry,
  }) {
    return MaterialApp(
      home: AdminWebPortalScope(
        child: Scaffold(
          body: AdminWebOverviewPanel(
            stats: stats,
            isLoading: isLoading,
            errorMessage: errorMessage,
            onRetry: onRetry,
            waitingCount: 1,
            clinicsAction: dummyAction('clinics'),
            referralsAction: dummyAction('referrals'),
            sponsoredAction: dummyAction('ads'),
            smsAction: dummyAction('sms'),
            ads: const [],
            appointments: const [],
          ),
        ),
      ),
    );
  }

  List<AdminStatCardData> buildCardsFromService(
    AdminWebMetricsService svc, {
    void Function(String id)? onNavigate,
  }) {
    final m = svc.snapshot;
    return [
      AdminStatCardData(
        id: 'patients',
        label: 'Patients',
        value: m?.patients,
        icon: Icons.people_outline_rounded,
        onTap: () => onNavigate?.call('patients'),
      ),
      AdminStatCardData(
        id: 'dentists',
        label: 'Doctors',
        value: m?.doctors,
        icon: Icons.medical_services_outlined,
        onTap: () => onNavigate?.call('dentists'),
      ),
      AdminStatCardData(
        id: 'clinics',
        label: 'Clinics',
        value: m?.clinics,
        icon: Icons.local_hospital_outlined,
        onTap: () => onNavigate?.call('clinics'),
      ),
      AdminStatCardData(
        id: 'total_referrals',
        label: 'Total Referrals',
        value: m?.totalReferrals,
        icon: Icons.share_outlined,
        onTap: () => onNavigate?.call('total_referrals'),
      ),
      AdminStatCardData(
        id: 'appointments',
        label: 'Total Appointments',
        value: m?.totalAppointments,
        icon: Icons.calendar_today_outlined,
        onTap: () => onNavigate?.call('appointments'),
      ),
      AdminStatCardData(
        id: 'sub_admins',
        label: 'Active Coordinators',
        value: m?.activeCoordinators,
        restricted: m != null && m.activeCoordinators == null,
        icon: Icons.supervisor_account_rounded,
        onTap: () => onNavigate?.call('sub_admins'),
      ),
      AdminStatCardData(
        id: 'pending_doctors',
        label: 'Doctors pending verification',
        value: m?.doctorsPendingVerification,
        icon: Icons.verified_user_outlined,
        accentRed: (m?.doctorsPendingVerification ?? 0) > 0,
        onTap: () => onNavigate?.call('pending_doctors'),
      ),
      AdminStatCardData(
        id: 'waiting',
        label: 'Requests awaiting a doctor',
        value: m?.requestsAwaitingDoctor,
        icon: Icons.hourglass_bottom_rounded,
        accentRed: true,
        onTap: () => onNavigate?.call('waiting'),
      ),
    ];
  }

  testWidgets('1. Displays exact live Staging backend counts and navigates on tap for all 8 cards',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    AdminWebMetricsService.debugFetchMetricsOverride = () async => {
          'success': true,
          'scope': 'main_admin',
          'fetchedAt': '2026-12-15T07:21:55.094Z',
          'metrics': {
            'patients': 55,
            'doctors': 22,
            'clinics': 9,
            'totalReferrals': 20,
            'pendingReferrals': 10,
            'totalAppointments': 19,
            'pendingAppointments': 8,
            'completedAppointments': 0,
            'cancelledAppointments': 2,
            'activeCoordinators': 1,
            'doctorsPendingVerification': 0,
            'requestsAwaitingDoctor': 1,
            'districts': 17,
            'assignments': 2,
          },
        };

    final svc = AdminWebMetricsService();
    await svc.refreshMetrics(force: true);
    expect(svc.hasLoaded, isTrue);
    expect(svc.errorMessage, isNull);

    final tappedIds = <String>[];
    await tester.pumpWidget(
      wrapPanel(
        stats: buildCardsFromService(svc, onNavigate: tappedIds.add),
        isLoading: svc.isLoading,
        errorMessage: svc.errorMessage,
      ),
    );
    await tester.pumpAndSettle();

    final expectedDisplayed = {
      'patients': '55',
      'dentists': '22',
      'clinics': '9',
      'total_referrals': '20',
      'appointments': '19',
      'sub_admins': '1',
      'pending_doctors': '0',
      'waiting': '1',
    };

    for (final entry in expectedDisplayed.entries) {
      final valueFinder = find.byKey(Key('admin_web_stat_value_${entry.key}'));
      expect(valueFinder, findsOneWidget);
      expect(tester.widget<Text>(valueFinder).data, entry.value);

      await tester.tap(find.byKey(Key('admin_web_stat_${entry.key}')));
      await tester.pump();
    }

    expect(tappedIds, expectedDisplayed.keys.toList());
  });

  testWidgets('2. Shows loading placeholders while fetching and NEVER silently displays 0 on API failure',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final completer = Completer<Map<String, dynamic>>();
    AdminWebMetricsService.debugFetchMetricsOverride = () => completer.future;

    final svc = AdminWebMetricsService();
    final refreshFuture = svc.refreshMetrics(force: true);

    await tester.pumpWidget(
      wrapPanel(
        stats: buildCardsFromService(svc),
        isLoading: svc.isLoading,
        errorMessage: svc.errorMessage,
      ),
    );

    // Loading state renders shimmer placeholders instead of 0
    expect(find.byKey(const Key('admin_web_stat_loading_patients')), findsOneWidget);
    expect(find.byKey(const Key('admin_web_stat_loading_clinics')), findsOneWidget);
    expect(find.byKey(const Key('admin_web_stat_value_patients')), findsNothing);

    // Complete with server failure
    completer.complete({
      'success': false,
      'statusCode': 500,
      'message': 'Unable to load live dashboard metrics from the server.',
    });
    await refreshFuture;

    await tester.pumpWidget(
      wrapPanel(
        stats: buildCardsFromService(svc),
        isLoading: svc.isLoading,
        errorMessage: svc.errorMessage,
        onRetry: () => svc.refreshMetrics(force: true),
      ),
    );
    await tester.pumpAndSettle();

    // Error banner visible and cards display '—' (NEVER silent '0')
    expect(find.byKey(const Key('admin_overview_error_banner')), findsOneWidget);
    expect(find.textContaining('Unable to load live dashboard metrics'), findsOneWidget);
    for (final id in ['patients', 'dentists', 'clinics', 'total_referrals', 'appointments', 'sub_admins', 'pending_doctors', 'waiting']) {
      final textWidget = tester.widget<Text>(find.byKey(Key('admin_web_stat_value_$id')));
      expect(textWidget.data, '—', reason: 'Card $id must display "—" instead of silent 0 on API error');
    }
  });

  test('3. Debounced refresh coalesces rapid Realtime bursts into a single backend call', () async {
    int fetchCount = 0;
    AdminWebMetricsService.debugFetchMetricsOverride = () async {
      fetchCount++;
      return {
        'success': true,
        'scope': 'main_admin',
        'fetchedAt': DateTime.now().toIso8601String(),
        'metrics': {
          'patients': 55,
          'doctors': 22,
          'clinics': 9,
          'totalReferrals': 20,
          'totalAppointments': 19,
          'activeCoordinators': 1,
          'doctorsPendingVerification': 0,
          'requestsAwaitingDoctor': 1,
        },
      };
    };

    final svc = AdminWebMetricsService();
    for (int i = 0; i < 6; i++) {
      svc.scheduleDebouncedRefresh(delay: const Duration(milliseconds: 80), force: true);
    }

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(fetchCount, 1);
    expect(svc.snapshot?.patients, 55);
  });

  test('4. Unrecoverable 401 token failure emits AdminWebSessionGuard expiry notice and does not show zeros', () async {
    SessionService().currentSession; // touch singleton
    AdminWebMetricsService.debugFetchMetricsOverride = () async => {
          'success': false,
          'statusCode': 401,
          'code': 'TOKEN_EXPIRED',
          'message': 'Invalid or expired token.',
        };

    final svc = AdminWebMetricsService();
    final res = await svc.refreshMetrics(force: true);
    expect(res, isNull);
    expect(svc.hasLoaded, isFalse);
    expect(svc.errorMessage, isNotNull);
    expect(AdminWebSessionGuard().sessionExpiredNotice.value, isNotNull);
  });
}
