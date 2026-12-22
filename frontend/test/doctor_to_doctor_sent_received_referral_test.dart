import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/refer_patient_flow_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late List<Map<String, dynamic>> serverReferrals;
  Map<String, dynamic>? lastCreatedPayload;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    serverReferrals = [];
    lastCreatedPayload = null;

    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      lastCreatedPayload = Map<String, dynamic>.from(payload);
      final id = 'ref-d2d-${serverReferrals.length + 1}';
      final created = <String, dynamic>{
        'id': id,
        'referralCode': 'REF-20261221-000${serverReferrals.length + 1}',
        'referrerPatientId': payload['referrerPatientId'] ?? '',
        'referrer_patient_id': payload['referrerPatientId'] ?? '',
        'referrerPatientName': 'Dr. Alice Referrer',
        'referrerPatientPhone': '9000000001',
        'referrerType': 'Doctor',
        'referredPatientId': payload['referredPatientId'],
        'referredPatientName': payload['referredPatientName'] ?? '',
        'referredPatientMobile': payload['referredPatientMobile'] ?? '',
        'referredPatientAge': payload['referredPatientAge'] ?? '34',
        'referredPatientGender': payload['referredPatientGender'] ?? 'Female',
        'referredPatientCity': payload['referredPatientCity'] ?? '',
        'referredPatientPincode': payload['referredPatientPincode'] ?? '',
        'referredPatientLocation': payload['referredPatientLocation'] ?? '',
        'requiredSpecialist': payload['requiredSpecialist'] ?? 'Dermatology',
        'clinicalComplaint': payload['clinicalComplaint'] ?? '',
        'doctorId': payload['doctorId'] ?? '',
        'doctor_id': payload['doctorId'] ?? '',
        'assigned_doctor_id': payload['doctorId'] ?? '',
        'doctorName': payload['doctorName'] ?? 'Dr. Bob Specialist',
        'doctorClinicName': payload['doctorClinicName'] ?? 'Bob Skin Clinic',
        'doctorCity': payload['doctorCity'] ?? 'Vizag',
        'doctorPincode': payload['doctorPincode'] ?? '530001',
        'doctorLocation': payload['doctorLocation'] ?? 'MVP Colony',
        'status': 'Pending',
        'referralDate': DateTime(2026, 12, 21).toIso8601String(),
      };
      serverReferrals.insert(0, created);
      return {'success': true, 'referral': created};
    };

    ApiService.debugFetchMyPatientReferralsOverride = ({String? userId}) async {
      final uid = (userId ?? '').trim();
      return serverReferrals
          .where((r) =>
              (r['referrerPatientId'] ?? '').toString().trim() == uid ||
              (r['referrer_patient_id'] ?? '').toString().trim() == uid)
          .toList();
    };

    ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
      final userToDentist = {
        'user-doc-a': 'doc-a',
        'user-doc-b': 'doc-b',
        'user-doc-c': 'doc-c',
      };
      final raw = ((doctorId != null && doctorId.trim().isNotEmpty)
              ? doctorId
              : (SessionService().currentSession?.userId ?? ''))
          .trim();
      final resolved = userToDentist[raw] ?? raw;
      return serverReferrals
          .where((r) {
            final rDoc = (r['doctorId'] ?? '').toString().trim();
            final rAssigned = (r['assigned_doctor_id'] ?? '').toString().trim();
            return rDoc == raw ||
                rAssigned == raw ||
                rDoc == resolved ||
                rAssigned == resolved;
          })
          .toList();
    };

    ApiService.debugAcceptPatientReferralOverride =
        (String referralId, {String? confirmedTimeSlot}) async {
      for (final r in serverReferrals) {
        if (r['id'] == referralId) {
          r['status'] = 'Accepted';
          return {'success': true, 'referral': Map<String, dynamic>.from(r)};
        }
      }
      return {'success': false, 'message': 'Not found'};
    };

    ApiService.debugRejectPatientReferralOverride =
        (String referralId, {String? rejectionReason}) async {
      for (final r in serverReferrals) {
        if (r['id'] == referralId) {
          r['status'] = 'Rejected';
          r['rejectionReason'] = rejectionReason ?? '';
          return {'success': true, 'referral': Map<String, dynamic>.from(r)};
        }
      }
      return {'success': false, 'message': 'Not found'};
    };

    ApiService.debugUpdatePatientReferralStatusOverride =
        (String referralId, {required String status, String? reason}) async {
      for (final r in serverReferrals) {
        if (r['id'] == referralId) {
          r['status'] = status;
          return {'success': true, 'referral': Map<String, dynamic>.from(r)};
        }
      }
      return {'success': false, 'message': 'Not found'};
    };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
  });

  tearDown(() async {
    ApiService.debugCreateReferralPayloadOverride = null;
    ApiService.debugFetchMyPatientReferralsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugAcceptPatientReferralOverride = null;
    ApiService.debugRejectPatientReferralOverride = null;
    ApiService.debugUpdatePatientReferralStatusOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  Future<void> loginAsDoctor({
    required String dentistId,
    required String userId,
    required String name,
    required String email,
    required String phone,
    String specialty = 'General Dentistry',
    String clinicName = 'Clinic',
  }) async {
    await SessionService().saveSession(
      userId: userId,
      role: 'Dentist',
      name: name,
      email: email,
      phone: phone,
      token: 'jwt-$dentistId',
      metadata: {'dentistId': dentistId, 'userId': userId},
    );
    service.registerDoctor(
      id: dentistId,
      userId: userId,
      name: name,
      specialty: specialty,
      qualification: 'BDS, MDS',
      experienceYears: 8,
      clinicName: clinicName,
      phone: phone,
      email: email,
      licenseNumber: 'LIC-$dentistId',
    );
  }

  Future<void> openSheet(
    WidgetTester tester, {
    String initialDoctorTab = 'received',
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                key: const Key('open_sheet'),
                onPressed: () => ReferredPatientsSheet.show(
                  ctx,
                  initialDoctorTab: initialDoctorTab,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open_sheet')));
    await tester.pumpAndSettle();
  }

  group('Full Doctor A -> Doctor B lifecycle & Doctor C isolation', () {
    final lifecycleServer = <Map<String, dynamic>>[];
    String refId = '';

    setUp(() {
      serverReferrals = lifecycleServer;
    });

    testWidgets(
        '1 & 2. Doctor A submits referral preserving patient address and sees read-only Sent view',
        (tester) async {
      lifecycleServer.clear();
      await loginAsDoctor(
        dentistId: 'doc-a',
        userId: 'user-doc-a',
        name: 'Dr. Alice Referrer',
        email: 'alice@gshealth.test',
        phone: '9000000001',
        clinicName: 'Alice Dental Care',
      );

      final createRes = await service.submitPatientReferral(
        referrerPatientId: 'user-doc-a',
        referredPatientId: 'pat-101',
        referredPatientName: 'Meera Patient',
        referredPatientMobile: '9123456789',
        referredPatientAge: '34',
        referredPatientGender: 'Female',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500032',
        referredPatientLocation: 'Gachibowli',
        requiredSpecialist: 'Dermatology',
        clinicalComplaint: 'Chronic rash needing specialist review',
        doctorId: 'doc-b',
        doctorName: 'Dr. Bob Specialist',
        doctorClinicName: 'Bob Skin Clinic',
        doctorCity: 'Vizag',
        doctorPincode: '530001',
        doctorLocation: 'MVP Colony',
      );
      expect(createRes['success'], isTrue);
      refId = createRes['referral']['id'] as String;
      expect(lastCreatedPayload?['referredPatientCity'], 'Hyderabad');
      expect(lastCreatedPayload?['referredPatientPincode'], '500032');
      expect(lastCreatedPayload?['referredPatientLocation'], 'Gachibowli');
      expect(lastCreatedPayload?['doctorCity'], 'Vizag');

      await openSheet(tester);
      expect(find.byKey(const Key('referred_sheet_tab_received')), findsOneWidget);
      expect(find.byKey(const Key('referred_sheet_tab_sent')), findsOneWidget);
      expect(find.text('Received (0)'), findsOneWidget);
      expect(find.text('Sent (1)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('referred_sheet_tab_sent')));
      await tester.pumpAndSettle();

      expect(find.text('Meera Patient'), findsOneWidget);
      expect(find.byKey(Key('referred_sheet_sent_to_$refId')), findsOneWidget);
      expect(find.textContaining('Referred To: Dr. Bob Specialist'), findsOneWidget);
      expect(find.textContaining('Pending'), findsWidgets);
      expect(find.byKey(Key('referred_sheet_accept_btn_$refId')), findsNothing);
      expect(find.byKey(Key('referred_sheet_decline_btn_$refId')), findsNothing);
      expect(find.byKey(Key('referred_sheet_contacted_btn_$refId')), findsNothing);
      expect(find.byKey(Key('referred_sheet_completed_btn_$refId')), findsNothing);
      expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
      expect(find.byKey(Key('referred_sheet_referrer_section_$refId')), findsNothing);
    });

    testWidgets('3 & 4. Doctor B sees referral in Received tab and accepts it',
        (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-b',
        userId: 'user-doc-b',
        name: 'Dr. Bob Specialist',
        email: 'bob@gshealth.test',
        phone: '9000000002',
        specialty: 'Dermatology',
        clinicName: 'Bob Skin Clinic',
      );
      await openSheet(tester);
      expect(find.text('Received (1)'), findsOneWidget);
      expect(find.text('Sent (0)'), findsOneWidget);
      expect(find.text('Meera Patient'), findsOneWidget);
      expect(find.byKey(Key('referred_sheet_accept_btn_$refId')), findsOneWidget);
      expect(find.byKey(Key('referred_sheet_decline_btn_$refId')), findsOneWidget);
      expect(find.textContaining('Referred By: Dr. Alice Referrer'), findsOneWidget);

      final acceptBtn = find.byKey(Key('referred_sheet_accept_btn_$refId'));
      await tester.ensureVisible(acceptBtn);
      await tester.pumpAndSettle();
      await tester.tap(acceptBtn);
      await tester.pumpAndSettle();
      expect(lifecycleServer.first['status'], 'Accepted');
    });

    testWidgets('5. Doctor A sees Accepted status on Sent tab', (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-a',
        userId: 'user-doc-a',
        name: 'Dr. Alice Referrer',
        email: 'alice@gshealth.test',
        phone: '9000000001',
      );
      await openSheet(tester, initialDoctorTab: 'sent');
      expect(
        find.descendant(
          of: find.byKey(Key('referral_status_badge_$refId')),
          matching: find.text('Accepted'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('6a. Doctor B updates status to Contacted', (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-b',
        userId: 'user-doc-b',
        name: 'Dr. Bob Specialist',
        email: 'bob@gshealth.test',
        phone: '9000000002',
      );
      await openSheet(tester);
      final contactedBtn = find.byKey(Key('referred_sheet_contacted_btn_$refId'));
      await tester.ensureVisible(contactedBtn);
      await tester.pumpAndSettle();
      await tester.tap(contactedBtn);
      await tester.pumpAndSettle();
      expect(lifecycleServer.first['status'], 'Contacted');
    });

    testWidgets(
        '7a. Doctor A sees Contacted status in non-red color on Sent tab',
        (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-a',
        userId: 'user-doc-a',
        name: 'Dr. Alice Referrer',
        email: 'alice@gshealth.test',
        phone: '9000000001',
      );
      await openSheet(tester, initialDoctorTab: 'sent');
      final badgeFinder = find.descendant(
        of: find.byKey(Key('referral_status_badge_$refId')),
        matching: find.text('Contacted'),
      );
      expect(badgeFinder, findsOneWidget);
      final badgeText = tester.widget<Text>(badgeFinder);
      expect(badgeText.style?.color, isNot(equals(const Color(0xFFFE3434))));
    });

    testWidgets('6b. Doctor B updates status to Completed', (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-b',
        userId: 'user-doc-b',
        name: 'Dr. Bob Specialist',
        email: 'bob@gshealth.test',
        phone: '9000000002',
      );
      await openSheet(tester);
      final completedBtn = find.byKey(Key('referred_sheet_completed_btn_$refId'));
      await tester.ensureVisible(completedBtn);
      await tester.pumpAndSettle();
      await tester.tap(completedBtn);
      await tester.pumpAndSettle();
      expect(lifecycleServer.first['status'], 'Completed');
    });

    testWidgets('7b. Doctor A sees Completed status on Sent tab',
        (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-a',
        userId: 'user-doc-a',
        name: 'Dr. Alice Referrer',
        email: 'alice@gshealth.test',
        phone: '9000000001',
      );
      await openSheet(tester, initialDoctorTab: 'sent');
      expect(
        find.descendant(
          of: find.byKey(Key('referral_status_badge_$refId')),
          matching: find.text('Completed'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('9. Unrelated Doctor C sees neither Sent nor Received referral',
        (tester) async {
      await loginAsDoctor(
        dentistId: 'doc-c',
        userId: 'user-doc-c',
        name: 'Dr. Charlie Unrelated',
        email: 'charlie@gshealth.test',
        phone: '9000000003',
      );
      await openSheet(tester);
      expect(find.text('Received (0)'), findsOneWidget);
      expect(find.text('Sent (0)'), findsOneWidget);
      expect(find.text('Meera Patient'), findsNothing);
      await tester.tap(find.byKey(const Key('referred_sheet_tab_sent')));
      await tester.pumpAndSettle();
      expect(find.text('Meera Patient'), findsNothing);
      expect(find.text('No referrals sent yet.'), findsOneWidget);
    });
  });

  testWidgets('Doctor A sees rejection reason on Rejected sent referral',
      (tester) async {
    await loginAsDoctor(
      dentistId: 'doc-a',
      userId: 'user-doc-a',
      name: 'Dr. Alice Referrer',
      email: 'alice@gshealth.test',
      phone: '9000000001',
    );
    serverReferrals.add({
      'id': 'ref-rej-1',
      'referrerPatientId': 'user-doc-a',
      'referredPatientName': 'Kiran Rejected',
      'referredPatientMobile': '9888877777',
      'requiredSpecialist': 'Orthodontics',
      'doctorId': 'doc-b',
      'doctorName': 'Dr. Bob Specialist',
      'status': 'Rejected',
      'rejectionReason': 'Slot unavailable this week',
      'referralDate': DateTime(2026, 12, 20).toIso8601String(),
    });

    await openSheet(tester, initialDoctorTab: 'sent');
    expect(find.text('Kiran Rejected'), findsOneWidget);
    expect(find.text('Rejected'), findsWidgets);
    expect(find.textContaining('Slot unavailable this week'), findsOneWidget);
    expect(find.byKey(const Key('referred_sheet_accept_btn_ref-rej-1')),
        findsNothing);
  });

  testWidgets(
      'Refer New button keeps doctor in dentist referral flow (does not push Patient ReferAFriendScreen)',
      (tester) async {
    await loginAsDoctor(
      dentistId: 'doc-a',
      userId: 'user-doc-a',
      name: 'Dr. Alice Referrer',
      email: 'alice@gshealth.test',
      phone: '9000000001',
    );
    await openSheet(tester, initialDoctorTab: 'sent');

    await tester.tap(find.text('Refer New'));
    await tester.pumpAndSettle();
    expect(find.byType(ReferAFriendScreen), findsNothing);
    // Closes sheet cleanly and opens the doctor dialog instead of Patient screen
    expect(find.byType(ReferPatientFlowDialog), findsOneWidget);
  });

  testWidgets(
      '10. Patient-to-doctor session keeps existing view without Sent/Received toggle',
      (tester) async {
    await SessionService().saveSession(
      userId: 'pat-1',
      role: 'Patient',
      name: 'Anu',
      email: 'anu@gshealth.test',
      phone: '9876543210',
      token: 'pat-jwt',
    );
    serverReferrals.add({
      'id': 'ref-pat-1',
      'referrerPatientId': 'pat-1',
      'referredPatientName': 'Ravi Friend',
      'referredPatientMobile': '9777766666',
      'requiredSpecialist': 'Dermatology',
      'doctorId': 'doc-b',
      'doctorName': 'Dr. Bob Specialist',
      'status': 'Pending',
      'referralDate': DateTime(2026, 12, 21).toIso8601String(),
    });

    await openSheet(tester);
    expect(find.byKey(const Key('referred_sheet_tab_received')), findsNothing);
    expect(find.byKey(const Key('referred_sheet_tab_sent')), findsNothing);
    expect(find.text('Ravi Friend'), findsOneWidget);
    expect(find.byKey(const Key('referred_sheet_accept_btn_ref-pat-1')),
        findsNothing);
  });

  test('AppNotificationModel preserves optional type and referralId', () {
    final notif = AppNotificationModel.fromJson({
      'id': 'n-1',
      'recipientRole': 'Dentist',
      'recipientId': 'user-doc-a',
      'title': 'Referral Update',
      'message': 'Your referral for Meera was accepted.',
      'timestamp': '2026-12-21T05:00:00.000Z',
      'isRead': false,
      'type': 'REFERRAL_ACCEPTED',
      'referral_id': 'ref-d2d-1',
    });
    expect(notif.type, 'REFERRAL_ACCEPTED');
    expect(notif.referralId, 'ref-d2d-1');
    final roundTrip = AppNotificationModel.fromJson(notif.toJson());
    expect(roundTrip.type, 'REFERRAL_ACCEPTED');
    expect(roundTrip.referralId, 'ref-d2d-1');
  });
}
