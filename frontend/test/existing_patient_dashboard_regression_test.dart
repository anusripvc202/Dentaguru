import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/routes/app_router.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_profile_completion_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void installNoNetworkOverrides() {
    ApiService.debugFetchAppointmentsOverride = ({String? patientId, String? dentistId}) async => [];
    ApiService.debugAdminAppointmentsOverride = () async => [];
    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async => [];
    ApiService.debugFetchDoctorLanguagesOverride = ({bool includeUnavailable = false}) async => ['English'];
    ApiService.debugFetchDentistsOverride = ({
      String? state,
      String? city,
      String? pincode,
      String? specialty,
      String? availability,
      String? language,
      List<String>? languages,
      String? search,
      bool includeUnavailable = false,
    }) async => [];
    ApiService.debugFetchClinicsOverride = () async => [];
    ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async => [];
    ApiService.debugFetchClinicReferralsOverride = ({String? clinicId, String? clinicName}) async => [];
    ApiService.debugFetchConversationsOverride = () async => [];
    ApiService.debugFetchMyDoctorsOverride = ({required String patientId}) async => <String>[];
  }

  void clearOverrides() {
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugAdminAppointmentsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchDoctorLanguagesOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugFetchClinicReferralsOverride = null;
    ApiService.debugFetchConversationsOverride = null;
    ApiService.debugFetchMyDoctorsOverride = null;
  }

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    installNoNetworkOverrides();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    clearOverrides();
    await SessionService().clearSession();
  });

  test('Cold-start _loadFromStorage does not overwrite already-hydrated active session patient', () async {
    // Seed stale unrelated patient profile on disk before SessionService session hydrates
    SharedPreferences.setMockInitialValues({
      'dentaguru_patient_profile': jsonEncode({
        'id': 'stale-other-patient-id',
        'name': 'Stale User',
        'email': 'stale@example.com',
        'phone': '9000000000',
        'age': '',
        'gender': '',
        'bloodGroup': '',
        'emergencyContact': '',
        'address': '',
        'city': '',
        'state': '',
        'pincode': '',
      }),
    });

    await SessionService().saveSession(
      token: 'jwt-migrated-patient',
      role: 'Patient',
      userId: 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
      email: 'user_9063663180@dentaguru.internal',
      phone: '9063663180',
      name: 'Patient',
    );

    final svc = PatientProblemService();
    svc.updatePatientProfile(
      id: 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
      name: 'Patient',
      email: 'user_9063663180@dentaguru.internal',
      phone: '9063663180',
      age: '',
      gender: '',
      bloodGroup: '',
      emergencyContact: '9063663180',
      syncRemote: false,
    );

    // Blood group stays empty instead of hardcoded 'O Positive (O+)'
    expect(svc.currentPatient.bloodGroup, isEmpty);

    // Simulated delayed constructor disk load completes AFTER session hydration
    await svc.reloadFromStorageForTest();

    expect(svc.currentPatient.id, 'bed5a377-50d2-4a05-9183-57df39f2eb8c');
    expect(svc.currentPatient.phone, '9063663180');
    expect(svc.currentPatient.name, 'Patient');
  });

  test('ApiService.resolveExistingChatRoomId matches migrated roomIds like CHAT_ANU__SRI', () {
    final conversations = [
      {
        'roomId': 'CHAT_ANU__SRI',
        'conversationId': 'bec1d254-0000-0000-0000-000000000001',
        'doctorId': '7740404b-9c8c-4ca5-af0a-fe0f9ad79f6e',
        'doctorName': 'Dr. sri',
        'senderIds': ['7740404b-9c8c-4ca5-af0a-fe0f9ad79f6e', 'bed5a377-50d2-4a05-9183-57df39f2eb8c'],
      },
    ];

    expect(
      ApiService.resolveExistingChatRoomId(
        conversations,
        doctorId: '7740404b-9c8c-4ca5-af0a-fe0f9ad79f6e',
        doctorName: 'Dr. sri',
      ),
      'CHAT_ANU__SRI',
    );

    expect(
      ApiService.resolveExistingChatRoomId(
        conversations,
        doctorId: null,
        doctorName: 'Dr. sri',
      ),
      'CHAT_ANU__SRI',
    );

    expect(
      ApiService.resolveExistingChatRoomId(
        conversations,
        doctorId: 'other-doc',
        doctorName: 'Dr. Unknown',
      ),
      isNull,
    );
  });

  Future<void> pumpFrames(WidgetTester tester, {int count = 5, int ms = 250}) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(Duration(milliseconds: ms));
    }
  }

  testWidgets('Existing patient with incomplete stub profile + history can open My Visits and Health Locker directly', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final svc = PatientProblemService();
    svc.updatePatientProfile(
      id: 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
      name: 'Patient',
      email: 'user_9063663180@dentaguru.internal',
      phone: '9063663180',
      age: '',
      gender: '',
      bloodGroup: '',
      emergencyContact: '9063663180',
      syncRemote: false,
    );
    expect(svc.currentPatient.isProfileComplete, isFalse);

    // Seed an existing historical appointment via API override & sync for this patient
    ApiService.debugFetchAppointmentsOverride = ({String? patientId, String? dentistId}) async => [
      {
        'id': 'appt-hist-1',
        'patient_id': 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
        'patient_name': 'Patient',
        'status': 'COMPLETED',
        'problem_category': 'General Consultation',
        'notes': 'Historical checkup',
        'appointment_date': '2025-11-10',
        'time_slot': '10:00 AM',
      },
    ];
    await svc.syncAppointmentsFromApi();

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const PatientDashboardScreen(),
        ),
      ),
    );
    await pumpFrames(tester);

    // Tapping Find tab opens FindDoctorsScreen directly instead of forcing PatientProfileCompletionScreen
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Find'),
      ),
    );
    await pumpFrames(tester);
    expect(find.byType(FindDoctorsScreen), findsOneWidget);
    expect(find.byType(PatientProfileCompletionScreen), findsNothing);

    // Returning from Find returns cleanly to Dashboard
    final backFromFind = find.byKey(const Key('back_to_patient_dashboard_button'));
    if (backFromFind.evaluate().isNotEmpty) {
      await tester.tap(backFromFind);
      await pumpFrames(tester);
    }

    // Tapping Visits tab opens Visits directly instead of forcing PatientProfileCompletionScreen
    await tester.tap(find.text('Visits').first);
    await pumpFrames(tester);
    expect(find.byType(PatientProfileCompletionScreen), findsNothing);

    // Tapping Book Consultation FAB on Visits tab opens BookVisitFlowDialog directly (not registration/profile completion)
    await tester.tap(find.text('Book Consultation'));
    await pumpFrames(tester);
    expect(find.byType(BookVisitFlowDialog), findsOneWidget);
    expect(find.byType(PatientProfileCompletionScreen), findsNothing);

    // Close booking dialog, then verify Locker tab opens directly
    final closeBtn = find.byIcon(Icons.close_rounded);
    if (closeBtn.evaluate().isNotEmpty) {
      await tester.tap(closeBtn.first);
      await pumpFrames(tester);
    }

    // Tapping Locker tab opens Health Locker directly instead of forcing PatientProfileCompletionScreen
    await tester.tap(find.text('Locker').first);
    await pumpFrames(tester);
    expect(find.byType(PatientProfileCompletionScreen), findsNothing);
  });

  test('Unauthenticated access to /patient redirects to /login; /patient/find-doctors respects history vs new incomplete patient', () {
    expect(
      evaluateRouteRedirect(
        path: '/patient',
        session: null,
      ),
      equals('/login'),
    );
    expect(
      evaluateRouteRedirect(
        path: '/patient/find-doctors',
        session: null,
      ),
      equals('/login'),
    );

    final now = DateTime.now();
    final patientSession = UserSession(
      token: 'jwt-patient-test',
      role: 'Patient',
      userId: 'pat-123',
      createdAt: now,
      expiresAt: now.add(const Duration(hours: 1)),
    );

    // Existing registered patient with history & incomplete profile -> allowed directly
    expect(
      evaluateRouteRedirect(
        path: '/patient/find-doctors',
        session: patientSession,
        isPatientProfileComplete: false,
        hasExistingPatientHistory: true,
      ),
      isNull,
    );

    // Brand-new incomplete patient with no history -> redirected to profile completion
    expect(
      evaluateRouteRedirect(
        path: '/patient/find-doctors',
        session: patientSession,
        isPatientProfileComplete: false,
        hasExistingPatientHistory: false,
      ),
      startsWith('/patient/complete-profile'),
    );
  });
}
