import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late List<Map<String, dynamic>> serverSent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    serverSent = [];

    ApiService.debugFetchMyPatientReferralsOverride = ({String? userId}) async {
      final uid = (userId ?? '').trim();
      return serverSent
          .where((r) => (r['referrerPatientId'] ?? '').toString().trim() == uid)
          .toList();
    };
    ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async => [];
    ApiService.debugFetchClinicsOverride = () async => [];

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchMyPatientReferralsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  Future<void> loginAsDoc(String docId, String userId, String name, String email) async {
    await SessionService().saveSession(
      userId: userId,
      role: 'Dentist',
      name: name,
      email: email,
      phone: '9000000001',
      token: 'jwt-$docId',
      metadata: {'dentistId': docId, 'userId': userId},
    );
    service.registerDoctor(
      id: docId,
      userId: userId,
      name: name,
      specialty: 'General Dentistry',
      qualification: 'BDS',
      experienceYears: 6,
      clinicName: 'Alice Clinic',
      phone: '9000000001',
      email: email,
      licenseNumber: 'LIC-$docId',
    );
  }

  Future<void> pumpDashboard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: DentistTimelineScreen(initialTabIndex: 0)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('Empty state shows exact copy and Refer Patient CTA switches to Refer tab',
      (tester) async {
    await loginAsDoc('doc-a', 'u-doc-a', 'Dr. Alice', 'alice@gs.test');
    await pumpDashboard(tester);

    expect(find.text('My Sent Referrals (0)'), findsOneWidget);
    expect(find.text('No referrals sent yet.'), findsOneWidget);

    final cta = find.byKey(const Key('doctor_my_sent_referrals_cta'));
    await tester.ensureVisible(cta);
    await tester.tap(cta);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Refer to a specialist'), findsOneWidget);
  });

  testWidgets(
      'Shows latest 3 sent referrals (deduped, newest first), total count, safe status fallback, read-only details sheet, and View All Sent sheet',
      (tester) async {
    await loginAsDoc('doc-a', 'u-doc-a', 'Dr. Alice', 'alice@gs.test');
    serverSent = [
      // Oldest (should be excluded from top 3 preview, visible in View All)
      {
        'id': 'ref-1',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Patient Oldest',
        'referredPatientMobile': '9000000011',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'requiredSpecialist': 'Cardiology',
        'doctorClinicName': 'Heart Care',
        'status': 'Completed',
        'clinicalComplaint': 'Follow up ECG',
        'referralDate': '2026-12-01T10:00:00.000Z',
      },
      // Duplicate row for ref-2 — must be deduped
      {
        'id': 'ref-2',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Patient Two',
        'referredPatientMobile': '9000000012',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'requiredSpecialist': 'Dermatology',
        'doctorClinicName': 'Skin Center',
        'status': 'Contacted',
        'clinicalComplaint': 'Skin rash',
        'referralDate': '2026-12-10T10:00:00.000Z',
      },
      {
        'id': 'ref-2',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Patient Two',
        'referredPatientMobile': '9000000012',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'requiredSpecialist': 'Dermatology',
        'doctorClinicName': 'Skin Center',
        'status': 'Contacted',
        'clinicalComplaint': 'Skin rash',
        'referralDate': '2026-12-10T10:00:00.000Z',
      },
      // Unknown status fallback
      {
        'id': 'ref-3',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Patient Three',
        'referredPatientMobile': '9000000013',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'requiredSpecialist': 'Orthodontics',
        'doctorClinicName': 'Ortho Plus',
        'status': 'Under Review',
        'clinicalComplaint': 'Braces consult',
        'referralDate': '2026-12-15T10:00:00.000Z',
      },
      // Newest
      {
        'id': 'ref-4',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Patient Newest',
        'referredPatientMobile': '9000000014',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'requiredSpecialist': 'Neurology',
        'doctorClinicName': 'Neuro Hub',
        'status': 'Accepted',
        'clinicalComplaint': 'Migraine',
        'referralDate': '2026-12-20T10:00:00.000Z',
      },
      // Unrelated referral owned by Doctor B — MUST NOT appear
      {
        'id': 'ref-foreign',
        'referrerPatientId': 'u-doc-b',
        'referredPatientName': 'Foreign Secret Patient',
        'referredPatientMobile': '9999999999',
        'doctorId': 'doc-c',
        'doctorName': 'Dr. Charlie',
        'status': 'Pending',
        'referralDate': '2026-12-21T10:00:00.000Z',
      },
    ];

    await pumpDashboard(tester);

    // Count is 4 (deduped, foreign excluded)
    expect(find.text('My Sent Referrals (4)'), findsOneWidget);
    // Latest 3 shown on dashboard
    expect(find.text('Patient Newest'), findsOneWidget);
    expect(find.text('Patient Three'), findsOneWidget);
    expect(find.text('Patient Two'), findsOneWidget);
    expect(find.text('Patient Oldest'), findsNothing);
    expect(find.text('Foreign Secret Patient'), findsNothing);

    // Status labels incl. safe fallback
    expect(find.text('Accepted'), findsOneWidget);
    expect(find.text('Under Review'), findsOneWidget);
    expect(find.text('Contacted'), findsOneWidget);

    // No receiving-doctor actions on dashboard sent cards
    expect(find.text('Accept Referral'), findsNothing);
    expect(find.text('Mark Contacted'), findsNothing);
    expect(find.text('Mark Completed'), findsNothing);

    // Tap newest card -> opens read-only ReferralDetailsContent
    final card = find.byKey(const Key('doctor_sent_referral_card_ref-4'));
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferralDetailsContent), findsOneWidget);
    expect(find.byKey(const Key('referred_sheet_accept_btn_ref-4')), findsNothing);
    expect(find.byKey(const Key('referred_sheet_decline_btn_ref-4')), findsNothing);

    // Close details sheet and tap View All
    Navigator.of(tester.element(find.byType(ReferralDetailsContent))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final viewAll = find.byKey(const Key('doctor_my_sent_referrals_view_all'));
    await tester.ensureVisible(viewAll);
    await tester.tap(viewAll);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(ReferredPatientsSheet), findsOneWidget);
    expect(find.text('Patient Oldest'), findsOneWidget);
    expect(find.text('Foreign Secret Patient'), findsNothing);
  });

  testWidgets('Doctor C sees zero referrals belonging to Doctor A',
      (tester) async {
    await loginAsDoc('doc-c', 'u-doc-c', 'Dr. Charlie', 'charlie@gs.test');
    serverSent = [
      {
        'id': 'ref-a-only',
        'referrerPatientId': 'u-doc-a',
        'referredPatientName': 'Alice Only Patient',
        'referredPatientMobile': '9000000022',
        'doctorId': 'doc-b',
        'doctorName': 'Dr. Bob',
        'status': 'Pending',
        'referralDate': '2026-12-21T10:00:00.000Z',
      },
    ];
    await pumpDashboard(tester);
    expect(find.text('My Sent Referrals (0)'), findsOneWidget);
    expect(find.text('No referrals sent yet.'), findsOneWidget);
    expect(find.text('Alice Only Patient'), findsNothing);
  });
}
