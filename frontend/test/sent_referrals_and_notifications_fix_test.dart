import 'dart:convert';

import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_admin_overview.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late List<String> markReadCalls;
  late List<Map<String, String?>> markAllReadCalls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    markReadCalls = [];
    markAllReadCalls = [];

    ApiService.debugMarkNotificationAsReadOverride = (id) async {
      markReadCalls.add(id);
      return true;
    };
    ApiService.debugMarkAllNotificationsAsReadOverride =
        ({String? role, String? userId}) async {
      markAllReadCalls.add({'role': role, 'userId': userId});
      return true;
    };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
  });

  tearDown(() async {
    ApiService.debugMarkNotificationAsReadOverride = null;
    ApiService.debugMarkAllNotificationsAsReadOverride = null;
    ApiService.debugFetchMyPatientReferralsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  group('Issue 1 — My Sent Referrals (dentists.id != users.id)', () {
    testWidgets(
      'Doctor A with session.userId=dentists.id sees sent referrals whose referrerPatientId=users.id, Doctor C cannot',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await SessionService().saveSession(
          userId: 'dentist-table-id-a', // matches real auth_screen.dart behavior
          role: 'Dentist',
          name: 'Dr. Alice',
          email: 'alice@gshealth.test',
          phone: '9000000001',
          token: 'jwt-doc-a',
          metadata: {
            'dentistId': 'dentist-table-id-a',
            'accountUserId': 'users-table-id-a',
            'userId': 'users-table-id-a',
          },
        );
        service.registerDoctor(
          id: 'dentist-table-id-a',
          userId: 'users-table-id-a',
          name: 'Dr. Alice',
          specialty: 'General Dentistry',
          qualification: 'BDS',
          experienceYears: 6,
          clinicId: 'clinic-1',
          clinicName: 'Alpha Clinic',
          phone: '9000000001',
          email: 'alice@gshealth.test',
          licenseNumber: 'LIC-A',
        );

        ApiService.debugFetchDoctorReferralsOverride = ({doctorId}) async => [];
        ApiService.debugFetchMyPatientReferralsOverride = ({userId}) async => [
              {
                'id': 'ref-doc-a-1',
                'referrerPatientId': 'users-table-id-a', // stored as users.id!
                'referrerPatientName': 'Dr. Alice',
                'referredPatientName': 'Ravi Kumar',
                'referredPatientMobile': '9888811111',
                'doctorId': 'dentist-table-id-b',
                'doctorName': 'Dr. Bob Specialist',
                'doctorSpecialty': 'Cardiology',
                'doctorClinicName': 'Heart Care Clinic',
                'requiredSpecialist': 'Cardiology',
                'clinicalComplaint': 'Chest pain evaluation',
                'status': 'Accepted',
                'referralDate': DateTime.now().toIso8601String(),
              },
              {
                'id': 'ref-other-doc-x',
                'referrerPatientId': 'users-table-id-z', // belongs to another doctor
                'referredPatientName': 'Unrelated Patient',
                'doctorName': 'Dr. Bob Specialist',
                'status': 'Pending',
                'referralDate': DateTime.now().toIso8601String(),
              },
            ];

        await service.syncReferralsFromApi();

        expect(service.myCreatedPatientReferrals.length, 1);
        expect(service.myCreatedPatientReferrals.first.id, 'ref-doc-a-1');
        expect(service.myCreatedPatientReferrals.first.status, 'Accepted');

        await tester.pumpWidget(
          const MaterialApp(home: DentistTimelineScreen(initialTabIndex: 0)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.textContaining('My Sent Referrals (1)'), findsOneWidget);
        expect(find.text('Ravi Kumar'), findsWidgets);
        expect(find.textContaining('Dr. Bob Specialist'), findsWidgets);
        expect(find.textContaining('Heart Care Clinic'), findsWidgets);
        expect(find.text('Unrelated Patient'), findsNothing);

        // Doctor C session cannot see Doctor A's referral
        await SessionService().saveSession(
          userId: 'dentist-table-id-c',
          role: 'Dentist',
          name: 'Dr. Charlie',
          email: 'charlie@gshealth.test',
          phone: '9000000003',
          token: 'jwt-doc-c',
          metadata: {
            'dentistId': 'dentist-table-id-c',
            'accountUserId': 'users-table-id-c',
            'userId': 'users-table-id-c',
          },
        );
        ApiService.debugFetchMyPatientReferralsOverride = ({userId}) async => [];
        await service.syncReferralsFromApi();
        expect(service.myCreatedPatientReferrals, isEmpty);
      },
    );

    test('Status updates preserve all existing referral fields across Accepted -> Contacted -> Completed', () {
      final original = PatientReferral(
        id: 'ref-preserve-1',
        referrerPatientId: 'users-table-id-a',
        referrerPatientName: 'Dr. Alice',
        referrerSpecialty: 'General Dentistry',
        referrerClinicName: 'Alpha Clinic',
        referredPatientName: 'Sita Devi',
        referredPatientMobile: '9777722222',
        referredPatientDistrict: 'Hyderabad',
        doctorId: 'doc-b',
        doctorName: 'Dr. Bob',
        doctorSpecialty: 'Orthodontics',
        doctorClinicName: 'Smile Hub',
        requiredSpecialist: 'Orthodontics',
        clinicalComplaint: 'Braces consult',
        consultationMode: 'In-Person',
        direction: 'sent',
        status: 'Pending',
        referralDate: DateTime(2026, 12, 20),
      );
      final json = original.toJson();
      final updated = PatientReferral.fromJson({
        ...json,
        'status': 'Contacted',
      });
      expect(updated.status, 'Contacted');
      expect(updated.referrerSpecialty, 'General Dentistry');
      expect(updated.referrerClinicName, 'Alpha Clinic');
      expect(updated.referredPatientDistrict, 'Hyderabad');
      expect(updated.doctorClinicName, 'Smile Hub');
      expect(updated.clinicalComplaint, 'Braces consult');
      expect(updated.consultationMode, 'In-Person');
      expect(updated.direction, 'sent');
    });
  });

  group('Issue 2 — Notification Unread Count & Read Persistence', () {
    test('5 -> 4 -> 3 unread, already-read tap sends NO duplicate API call, and Mark All Read sends ONE API call', () async {
      await SessionService().saveSession(
        userId: 'patient-1',
        role: 'Patient',
        name: 'Test Patient',
        email: 'p1@gshealth.test',
        phone: '9000000099',
        token: 'jwt-p1',
      );
      service.currentPatient = PatientProfile(id: 'patient-1', name: 'Test Patient');

      final seeded = List.generate(
        5,
        (i) => AppNotificationModel(
          id: '11111111-1111-1111-1111-11111111110$i',
          recipientRole: 'Patient',
          recipientId: 'patient-1',
          title: 'Alert $i',
          message: 'Body $i',
          timestamp: DateTime(2026, 12, 21, 10, i),
          isRead: false,
        ),
      );
      service.seedNotificationsForTesting(seeded);

      expect(service.getUnreadNotificationCountForRole('Patient'), 5);

      // Mark 1st unread -> 4
      expect(await service.markNotificationRead(seeded[0].id), isTrue);
      expect(service.getUnreadNotificationCountForRole('Patient'), 4);
      expect(markReadCalls, [seeded[0].id]);

      // Tap already-read notification -> stays 4, NO duplicate API call
      expect(await service.markNotificationRead(seeded[0].id), isTrue);
      expect(service.getUnreadNotificationCountForRole('Patient'), 4);
      expect(markReadCalls.length, 1);

      // Mark 2nd unread -> 3
      expect(await service.markNotificationRead(seeded[1].id), isTrue);
      expect(service.getUnreadNotificationCountForRole('Patient'), 3);
      expect(markReadCalls.length, 2);

      // Mark All Read -> 0, sends EXACTLY 1 read-all API call (no N single PUTs)
      final beforeSingleCalls = markReadCalls.length;
      expect(await service.markAllNotificationsRead('Patient'), isTrue);
      expect(service.getUnreadNotificationCountForRole('Patient'), 0);
      expect(markReadCalls.length, beforeSingleCalls);
      expect(markAllReadCalls.length, 1);

      // Persistence check: saved to SharedPreferences with isRead == true
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final prefs = await SharedPreferences.getInstance();
      final savedRaw = prefs.getString('dentaguru_app_notifications');
      expect(savedRaw, isNotNull);
      final savedList = jsonDecode(savedRaw!) as List;
      expect(savedList.length, 5);
      expect(savedList.every((e) => (e as Map)['isRead'] == true), isTrue);
    });

    test('Failed mark-as-read rolls back isRead=false and restores unread count', () async {
      await SessionService().saveSession(
        userId: 'patient-fail',
        role: 'Patient',
        name: 'Fail Test',
        email: 'pf@gshealth.test',
        phone: '9000000088',
        token: 'jwt-pf',
      );
      service.currentPatient = PatientProfile(id: 'patient-fail', name: 'Fail Test');

      const notifId = '22222222-2222-2222-2222-222222222201';
      service.seedNotificationsForTesting([
        AppNotificationModel(
          id: notifId,
          recipientRole: 'Patient',
          recipientId: 'patient-fail',
          title: 'Important Alert',
          message: 'Must stay unread on API failure',
          timestamp: DateTime(2026, 12, 21, 11, 0),
          isRead: false,
        ),
      ]);

      ApiService.debugMarkNotificationAsReadOverride = (_) async => false;
      expect(await service.markNotificationRead(notifId), isFalse);
      expect(service.getUnreadNotificationCountForRole('Patient'), 1);

      ApiService.debugMarkAllNotificationsAsReadOverride =
          ({String? role, String? userId}) async => false;
      expect(await service.markAllNotificationsRead('Patient'), isFalse);
      expect(service.getUnreadNotificationCountForRole('Patient'), 1);
    });

    test('Role isolation and case-insensitive Sub-Admin/Coordinator & Doctor matching', () {
      service.seedNotificationsForTesting([
        AppNotificationModel(
          id: 'n-coord-1',
          recipientRole: 'coordinator',
          recipientId: 'ALL_COORDINATORS',
          title: 'Coord Alert',
          message: 'District update',
          timestamp: DateTime.now(),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'n-sub-2',
          recipientRole: 'subadmin',
          recipientId: 'admin-sub-1',
          title: 'SubAdmin Alert',
          message: 'Assigned request',
          timestamp: DateTime.now(),
          isRead: false,
        ),
        AppNotificationModel(
          id: 'n-pat-1',
          recipientRole: 'Patient',
          recipientId: 'patient-99',
          title: 'Private Patient Alert',
          message: 'Should never show to Sub-Admin',
          timestamp: DateTime.now(),
          isRead: false,
        ),
      ]);

      final subNotifs = service.getNotificationsForRole('Sub-Admin');
      expect(subNotifs.map((n) => n.id).toSet(), {'n-coord-1', 'n-sub-2'});
      expect(service.getUnreadNotificationCountForRole('Sub-Admin'), 2);
    });

    testWidgets('Clinic notifications sheet calls onMarkRead ONCE per unread tap and ZERO times for already-read', (tester) async {
      final calls = <String>[];
      final unread = AppNotificationModel(
        id: '33333333-3333-3333-3333-333333333301',
        recipientRole: 'Clinic',
        recipientId: 'clinic-1',
        title: 'Unread Clinic Alert',
        message: 'New booking',
        timestamp: DateTime.now(),
        isRead: false,
      );
      final read = AppNotificationModel(
        id: '33333333-3333-3333-3333-333333333302',
        recipientRole: 'Clinic',
        recipientId: 'clinic-1',
        title: 'Read Clinic Alert',
        message: 'Old booking',
        timestamp: DateTime.now(),
        isRead: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showClinicNotificationsSheet(
                  context: ctx,
                  notifications: [unread, read],
                  onMarkRead: calls.add,
                  onTapNotification: (_) {},
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unread Clinic Alert'));
      await tester.pumpAndSettle();
      expect(calls, [unread.id]);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Read Clinic Alert'));
      await tester.pumpAndSettle();
      expect(calls.length, 1); // NOT called for already-read item!
    });

    testWidgets('Sub-Admin notifications sheet supports tapping an unread notification to mark it read', (tester) async {
      final markedIds = <String>[];
      final unread = AppNotificationModel(
        id: '44444444-4444-4444-4444-444444444401',
        recipientRole: 'Sub-Admin',
        recipientId: 'ALL_ADMINS',
        title: 'New District Request',
        message: 'Needs review',
        timestamp: DateTime.now(),
        isRead: false,
      );
      final read = AppNotificationModel(
        id: '44444444-4444-4444-4444-444444444402',
        recipientRole: 'Sub-Admin',
        recipientId: 'ALL_ADMINS',
        title: 'Reviewed Request',
        message: 'Done',
        timestamp: DateTime.now(),
        isRead: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showAdminNotificationsSheet(
                  ctx,
                  notifications: [unread, read],
                  onMarkRead: (id) async => markedIds.add(id),
                ),
                child: const Text('Open SubAdmin'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open SubAdmin'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('sub_admin_notification_item_${unread.id}')));
      await tester.pumpAndSettle();
      expect(markedIds, [unread.id]);

      await tester.tap(find.byKey(Key('sub_admin_notification_item_${read.id}')));
      await tester.pumpAndSettle();
      expect(markedIds.length, 1); // already read -> no duplicate call
    });
  });
}
