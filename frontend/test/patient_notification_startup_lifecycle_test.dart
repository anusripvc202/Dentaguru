import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/services/supabase_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';

String _buildUnsignedTestJwt(Map<String, dynamic> payload) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}')).replaceAll('=', '');
  final body = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
  return '$header.$body.test_sig';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const patientAId = '11111111-1111-4111-8111-111111111111';
  const patientBId = '22222222-2222-4222-8222-222222222222';

  late String validPatientAToken;
  late String validPatientBToken;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugFetchNotificationsOverride = null;
    ApiService().clearAuthToken();

    final exp = DateTime.now().add(const Duration(days: 5)).millisecondsSinceEpoch ~/ 1000;
    validPatientAToken = _buildUnsignedTestJwt({'id': patientAId, 'role': 'Patient', 'exp': exp});
    validPatientBToken = _buildUnsignedTestJwt({'id': patientBId, 'role': 'Patient', 'exp': exp});

    await SessionService().clearSession(notifyBackend: false);
    PatientProblemService().seedNotificationsForTesting([]);
  });

  tearDown(() async {
    ApiService.debugFetchNotificationsOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    PatientProblemService().seedNotificationsForTesting([]);
  });

  test('1. Fresh app launch with existing valid Patient session clears stale Doctor flags and loads notifications immediately', () async {
    // Simulate stale doctor state left over in memory/cache before session restoration
    PatientProblemService().setDentistMode(true);
    PatientProblemService().currentDoctor = DoctorModel(
      id: 'stale-doc-id',
      userId: 'stale-doc-uid',
      name: 'Dr. Stale',
      specialty: 'Dentistry',
      qualification: 'BDS',
      experienceYears: 5,
      clinicName: 'Test Clinic',
      rating: 4.5,
      reviewCount: 10,
      consultationFee: '500',
      nextAvailableSlots: const ['10:00 AM'],
      status: 'Available',
      email: 'stale@test.local',
      phone: '9000000000',
    );

    // Persist a valid Patient A session directly into secure storage (simulating cold app launch)
    final savedSession = UserSession(
      userId: patientAId,
      role: 'Patient',
      token: validPatientAToken,
      realtimeToken: 'test-realtime-jwt',
      realtimeTokenExpiresAt: DateTime.now().add(const Duration(hours: 2)),
      name: 'Anu',
      phone: '9063663180',
      email: 'anu@test.local',
      createdAt: DateTime.now().subtract(const Duration(hours: 2)),
      expiresAt: DateTime.now().add(const Duration(days: 28)),
    );
    FlutterSecureStorage.setMockInitialValues({
      'dentaguru_secure_auth_session': savedSession.serialize(),
      'dentaguru_secure_auth_token': validPatientAToken,
      'dentaguru_secure_user_role': 'Patient',
      'dentaguru_secure_user_id': patientAId,
    });

    final capturedCalls = <Map<String, String?>>[];
    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      capturedCalls.add({'role': role, 'userId': userId});
      if (role?.toLowerCase() == 'patient' && userId == patientAId) {
        return [
          {
            'id': 'notif-a-1',
            'recipient_role': 'Patient',
            'recipient_id': patientAId,
            'title': 'Appointment Confirmed',
            'message': 'Your consultation with Dr. Rao is confirmed.',
            'is_read': false,
            'created_at': DateTime.now().toIso8601String(),
          },
          {
            'id': 'notif-a-2',
            'recipient_role': 'Patient',
            'recipient_id': patientAId,
            'title': 'New E-Prescription',
            'message': 'Dr. Rao uploaded your digital prescription.',
            'is_read': false,
            'created_at': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String(),
          },
        ];
      }
      return [];
    };

    // Cold-start session restoration (NO logout/login!)
    final restored = await SessionService().restoreAppSession();
    expect(restored, isNotNull);
    expect(restored!.userId, patientAId);

    // Wait briefly for immediate unawaited syncNotificationsFromApi to settle
    await Future<void>.delayed(const Duration(milliseconds: 150));

    // Stale doctor object MUST be cleared so role resolves strictly as Patient
    expect(PatientProblemService().currentDoctor, isNull);
    expect(
      capturedCalls.any((c) => c['role'] == 'Patient' && c['userId'] == patientAId),
      isTrue,
      reason: 'Expected restoreAppSession() to fetch notifications immediately as Patient for $patientAId, got $capturedCalls',
    );

    final loaded = PatientProblemService().getNotificationsForRole('Patient');
    expect(loaded.length, 2);
    expect(PatientProblemService().getUnreadNotificationCountForRole('Patient'), 2);
  });

  testWidgets('2, 3 & 4. Dashboard startup badge, background->foreground resume refresh, and live modal updates', (tester) async {
    await SessionService().saveSession(
      userId: patientAId,
      role: 'Patient',
      token: validPatientAToken,
      realtimeToken: 'test-realtime-jwt',
      realtimeTokenExpiresAt: DateTime.now().add(const Duration(hours: 2)),
      name: 'Anu',
      phone: '9063663180',
      email: 'anu@test.local',
    );
    PatientProblemService().updatePatientProfile(
      id: patientAId,
      name: 'Anu',
      phone: '9063663180',
      email: 'anu@test.local',
      age: '28',
      gender: 'Female',
      bloodGroup: 'A+',
      emergencyContact: '9063663180',
      pincode: '500001',
      syncRemote: false,
    );

    final backendNotifs = <Map<String, dynamic>>[
      {
        'id': 'notif-init-1',
        'recipient_role': 'Patient',
        'recipient_id': patientAId,
        'title': 'Welcome Notification',
        'message': 'Your appointment is scheduled for tomorrow.',
        'is_read': false,
        'created_at': DateTime.now().toIso8601String(),
      },
    ];

    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      if (role?.toLowerCase() == 'patient' && userId == patientAId) {
        return List<Map<String, dynamic>>.from(backendNotifs);
      }
      return [];
    };

    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const MaterialApp(home: PatientDashboardScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // Bell unread badge must immediately show '1' on startup
    expect(find.byKey(const Key('patient_unread_notifications_badge')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('patient_unread_notifications_badge')), matching: find.text('1')), findsOneWidget);

    // Simulate a new notification arriving while app is in background -> resumed to foreground
    backendNotifs.insert(0, {
      'id': 'notif-bg-2',
      'recipient_role': 'Patient',
      'recipient_id': patientAId,
      'title': 'Missed While Closed',
      'message': 'Dr. Sharma accepted your referral.',
      'is_read': false,
      'created_at': DateTime.now().add(const Duration(minutes: 2)).toIso8601String(),
    });

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));

    // Badge updates to '2' cleanly with zero duplicates
    expect(find.descendant(of: find.byKey(const Key('patient_unread_notifications_badge')), matching: find.text('2')), findsOneWidget);

    // Open the notifications modal and verify both notifications render immediately
    await tester.tap(find.byKey(const Key('patient_notifications_bell_button')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Missed While Closed'), findsOneWidget);
    expect(find.text('Welcome Notification'), findsOneWidget);

    // Receive a 3rd live notification while the modal is STILL OPEN -> ListenableBuilder updates live!
    backendNotifs.insert(0, {
      'id': 'notif-live-3',
      'recipient_role': 'Patient',
      'recipient_id': patientAId,
      'title': 'Live Prescription Ready',
      'message': 'View your new prescription in Health Locker.',
      'is_read': false,
      'created_at': DateTime.now().add(const Duration(minutes: 4)).toIso8601String(),
    });
    await PatientProblemService().syncNotificationsFromApi(role: 'Patient', userId: patientAId);
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Live Prescription Ready'), findsOneWidget);

    // Clean up proactive Realtime JWT refresh timer before testWidgets invariant check
    SupabaseService().clearRealtimeAuth();
  });

  test('5. Logout and login as a different Patient strictly isolates notifications (zero leakage)', () async {
    await SessionService().saveSession(
      userId: patientAId,
      role: 'Patient',
      token: validPatientAToken,
      realtimeToken: 'test-realtime-jwt',
      realtimeTokenExpiresAt: DateTime.now().add(const Duration(hours: 2)),
      name: 'Patient A',
      phone: '9000000001',
    );
    PatientProblemService().updatePatientProfile(
      id: patientAId,
      name: 'Patient A',
      phone: '9000000001',
      email: 'pata@test.local',
      age: '30',
      gender: 'Female',
      bloodGroup: 'B+',
      emergencyContact: '9000000001',
      syncRemote: false,
    );

    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      if (userId == patientAId) {
        return [
          {
            'id': 'notif-only-a',
            'recipient_role': 'Patient',
            'recipient_id': patientAId,
            'title': 'Private Alert for A',
            'message': 'Only A should see this.',
            'is_read': false,
            'created_at': DateTime.now().toIso8601String(),
          },
        ];
      }
      if (userId == patientBId) {
        return [
          {
            'id': 'notif-only-b',
            'recipient_role': 'Patient',
            'recipient_id': patientBId,
            'title': 'Private Alert for B',
            'message': 'Only B should see this.',
            'is_read': false,
            'created_at': DateTime.now().toIso8601String(),
          },
        ];
      }
      return [];
    };

    await PatientProblemService().syncNotificationsFromApi(role: 'Patient', userId: patientAId);
    expect(PatientProblemService().getNotificationsForRole('Patient').map((n) => n.id), ['notif-only-a']);

    // Logout Patient A
    await SessionService().clearSession(notifyBackend: false);
    expect(PatientProblemService().getNotificationsForRole('Patient'), isEmpty);

    // Login Patient B
    await SessionService().saveSession(
      userId: patientBId,
      role: 'Patient',
      token: validPatientBToken,
      realtimeToken: 'test-realtime-jwt-b',
      realtimeTokenExpiresAt: DateTime.now().add(const Duration(hours: 2)),
      name: 'Patient B',
      phone: '9000000002',
    );
    PatientProblemService().updatePatientProfile(
      id: patientBId,
      name: 'Patient B',
      phone: '9000000002',
      email: 'patb@test.local',
      age: '32',
      gender: 'Male',
      bloodGroup: 'O+',
      emergencyContact: '9000000002',
      syncRemote: false,
    );

    await PatientProblemService().syncNotificationsFromApi(role: 'Patient', userId: patientBId);
    final bNotifs = PatientProblemService().getNotificationsForRole('Patient');
    expect(bNotifs.map((n) => n.id).toList(), ['notif-only-b']);
    expect(bNotifs.any((n) => n.id == 'notif-only-a'), isFalse);
  });
}
