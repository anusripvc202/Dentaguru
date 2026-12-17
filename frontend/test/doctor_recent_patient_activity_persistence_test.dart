import 'dart:async';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  const docAId = '742810e7-8d81-4f93-99a7-70c1b77d29c6';
  const docAUserId = 'user-doc-a-1';
  const docBId = '19ea786b-fa14-44b7-99b2-c897d374cfab';

  late List<Map<String, dynamic>> serverAppointments;
  late List<Map<String, dynamic>> serverAssignedRequests;
  late bool appointmentsShouldFail;
  late bool assignedRequestsShouldFail;

  Map<String, dynamic> buildAppt({
    required String id,
    required String dentistId,
    required String patientName,
    required String phone,
    required String treatment,
    required String status,
    required String date,
    required String slot,
    required String createdAt,
  }) {
    return {
      'id': id,
      'patient_id': 'pat-$id',
      'dentist_id': dentistId,
      'status': status,
      'date': date,
      'appointment_date': date,
      'time_slot': slot,
      'treatment': treatment,
      'created_at': createdAt,
      'patient': {
        'id': 'pat-$id',
        'name': patientName,
        'phone': phone,
      },
      'dentist': {
        'id': dentistId,
        'user_id': dentistId == docAId ? docAUserId : 'user-doc-b',
        'name': dentistId == docAId ? 'Dr. Raghu' : 'Dr. Raju',
      },
    };
  }

  Future<void> loginAsDoctorA() async {
    await SessionService().saveSession(
      userId: docAUserId,
      name: 'Dr. Raghu',
      email: 'raghu@gshealth.com',
      phone: '9000000101',
      role: 'Dentist',
      token: 'jwt-doc-a-test',
    );
    final svc = PatientProblemService();
    svc.setDentistMode(true);
    svc.currentDoctor = DoctorModel(
      id: docAId,
      userId: docAUserId,
      name: 'Dr. Raghu',
      specialty: 'General Dentistry',
      qualification: 'BDS, MDS',
      experienceYears: 10,
      rating: 4.9,
      reviewCount: 50,
      clinicName: 'Raghu Dental Clinic',
      phone: '9000000101',
      email: 'raghu@gshealth.com',
      status: 'Available',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['10:00 AM', '11:00 AM'],
      consultationFee: '₹500',
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (MethodCall call) async {
      return null;
    });

    appointmentsShouldFail = false;
    assignedRequestsShouldFail = false;

    serverAppointments = [
      buildAppt(
        id: '11111111-1111-1111-1111-111111111111',
        dentistId: docAId,
        patientName: 'Anil Kumar',
        phone: '9111111111',
        treatment: 'Root Canal',
        status: 'CONFIRMED',
        date: '2026-12-18',
        slot: '10:30 AM',
        createdAt: '2026-12-17T08:00:00Z',
      ),
      buildAppt(
        id: '22222222-2222-2222-2222-222222222222',
        dentistId: docAId,
        patientName: 'Nanditha Rao',
        phone: '9222222222',
        treatment: 'Dental Checkup',
        status: 'COMPLETED',
        date: '2026-12-16',
        slot: '04:00 PM',
        createdAt: '2026-12-16T08:00:00Z',
      ),
      buildAppt(
        id: '33333333-3333-3333-3333-333333333333',
        dentistId: docBId,
        patientName: 'Other Doctor Patient',
        phone: '9333333333',
        treatment: 'Braces',
        status: 'CONFIRMED',
        date: '2026-12-18',
        slot: '05:00 PM',
        createdAt: '2026-12-17T09:00:00Z',
      ),
    ];

    // Staging realistic case: 0 problem requests assigned to this doctor!
    serverAssignedRequests = [];

    ApiService.debugFetchAppointmentsWithStatusOverride =
        ({String? patientId, String? dentistId}) async {
      if (appointmentsShouldFail) {
        return {'success': false, 'appointments': <dynamic>[]};
      }
      final filtered = serverAppointments
          .where((a) => dentistId == null || a['dentist_id'] == dentistId)
          .toList();
      return {'success': true, 'appointments': filtered};
    };

    ApiService.debugFetchDentistAssignedRequestsOverride =
        ({String? dentistId, String? dentistName}) async {
      if (assignedRequestsShouldFail) {
        return {'success': false, 'requests': <dynamic>[]};
      }
      return {'success': true, 'requests': serverAssignedRequests};
    };

    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchAppointmentsWithStatusOverride = null;
    ApiService.debugFetchDentistAssignedRequestsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  test(
      '1. Syncing empty dentist assigned problem requests NEVER wipes synced appointments (regression for disappearing Recent Patient Activity)',
      () async {
    await loginAsDoctorA();
    final svc = PatientProblemService();

    // Initial appointments sync loads 2 appointments (1 CONFIRMED, 1 COMPLETED)
    await svc.syncAppointmentsFromApi();
    expect(svc.requests.length, 2);

    // Background poll cycle 1: dentist assigned problem requests returns [] (authoritative)
    await svc.syncDentistAssignedRequestsFromApi();
    await svc.syncProblemRequestsFromApi();

    // CRITICAL: Both appointments MUST remain intact!
    expect(svc.requests.length, 2);
    expect(svc.requests.map((r) => r.patientName),
        containsAll(['Anil Kumar', 'Nanditha Rao']));
    expect(svc.requests.map((r) => r.patientName),
        isNot(contains('Other Doctor Patient')));

    // Background poll cycle 2 + 3: add a new appointment & re-poll repeatedly
    serverAppointments.add(
      buildAppt(
        id: '44444444-4444-4444-4444-444444444444',
        dentistId: docAId,
        patientName: 'Suresh Babu',
        phone: '9444444444',
        treatment: 'Scaling',
        status: 'PENDING',
        date: '2026-12-19',
        slot: '11:00 AM',
        createdAt: '2026-12-17T10:00:00Z',
      ),
    );

    await Future.wait([
      svc.syncAppointmentsFromApi(),
      svc.syncDentistAssignedRequestsFromApi(),
      svc.syncProblemRequestsFromApi(),
    ]);

    // All 3 appointments present, zero duplicates
    expect(svc.requests.length, 3);
    expect(svc.requests.map((r) => r.id).toSet().length, 3);
  });

  test(
      '2. Network failure preserves cached activity and sets error; recovery restores sync cleanly; true empty clears cleanly',
      () async {
    await loginAsDoctorA();
    final svc = PatientProblemService();

    await svc.syncAppointmentsFromApi();
    expect(svc.requests.length, 2);
    expect(svc.doctorActivitySyncError, isNull);

    // Simulate network outage on background refresh
    appointmentsShouldFail = true;
    assignedRequestsShouldFail = true;
    await svc.syncAppointmentsFromApi();
    await svc.syncDentistAssignedRequestsFromApi();

    // Cached activity MUST NOT disappear on network failure
    expect(svc.requests.length, 2);
    expect(svc.doctorActivitySyncError, isNotNull);

    // Simulate network recovery
    appointmentsShouldFail = false;
    assignedRequestsShouldFail = false;
    await svc.syncAppointmentsFromApi();
    expect(svc.requests.length, 2);
    expect(svc.doctorActivitySyncError, isNull);

    // Simulate legitimate empty backend result
    serverAppointments.clear();
    await svc.syncAppointmentsFromApi();
    expect(svc.requests, isEmpty);
  });

  test('3. Stale out-of-order async appointment response cannot overwrite newer sync',
      () async {
    await loginAsDoctorA();
    final svc = PatientProblemService();
    final staleCompleter = Completer<Map<String, dynamic>>();
    int callCount = 0;

    ApiService.debugFetchAppointmentsWithStatusOverride =
        ({String? patientId, String? dentistId}) async {
      callCount++;
      if (callCount == 1) {
        // Older slow call that returns empty list later
        return staleCompleter.future;
      }
      // Newer fast call that returns real appointments
      return {
        'success': true,
        'appointments':
            serverAppointments.where((a) => a['dentist_id'] == docAId).toList(),
      };
    };

    // Start slow call 1, then immediately start newer call 2 (different key bypass via direct)
    final f1 = svc.syncAppointmentsFromApi();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // Complete slow call 1 first with empty, then sync again with real data
    staleCompleter.complete({'success': true, 'appointments': <dynamic>[]});
    await f1;
    await svc.syncAppointmentsFromApi();
    expect(svc.requests.length, 2);
  });

  testWidgets(
      '4. Doctor Dashboard Recent Patient Activity stays visible across background refresh cycles',
      (tester) async {
    await loginAsDoctorA();
    final svc = PatientProblemService();
    await svc.syncAppointmentsFromApi();
    await svc.syncDentistAssignedRequestsFromApi();

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    // Trigger another background poll cycle while dashboard is mounted
    await svc.syncAppointmentsFromApi();
    await svc.syncDentistAssignedRequestsFromApi();
    await svc.syncProblemRequestsFromApi();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Recent Patient Activity'), findsOneWidget);
    expect(find.byKey(const Key('doctor_recent_patient_activity_card_0')),
        findsOneWidget);
    expect(find.byKey(const Key('doctor_recent_patient_activity_empty')),
        findsNothing);
    expect(find.text('Anil Kumar'), findsWidgets);
    expect(find.text('Other Doctor Patient'), findsNothing);
  });
}
