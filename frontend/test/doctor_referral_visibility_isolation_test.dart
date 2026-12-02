import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late DoctorModel drNiharika;
  late DoctorModel drKumar;
  late DoctorModel drPriya;
  late Map<String, List<Map<String, dynamic>>> serverReferralsByDoctorId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();

    drNiharika = DoctorModel(
      id: 'dent-niharika',
      userId: 'usr-niharika',
      name: 'Dr. Niharika',
      specialty: 'Neurology',
      qualification: 'DM Neurology',
      experienceYears: 9,
      rating: 4.9,
      reviewCount: 30,
      clinicName: 'Neuro Care Institute',
      phone: '9381194774',
      email: 'niharika@gshealth.test',
      status: 'Available',
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '₹800',
    );
    drKumar = DoctorModel(
      id: 'dent-kumar',
      userId: 'usr-kumar',
      name: 'Dr. Kumar',
      specialty: 'Cardiology',
      qualification: 'DM Cardiology',
      experienceYears: 12,
      rating: 4.8,
      reviewCount: 45,
      clinicName: 'Heart Care Center',
      phone: '9381194775',
      email: 'kumar@gshealth.test',
      status: 'Available',
      nextAvailableSlots: const ['11:00 AM'],
      consultationFee: '₹900',
    );
    drPriya = DoctorModel(
      id: 'dent-priya',
      userId: 'usr-priya',
      name: 'Dr. Priya',
      specialty: 'Dermatology',
      qualification: 'MD Dermatology',
      experienceYears: 7,
      rating: 4.7,
      reviewCount: 25,
      clinicName: 'Skin & Care Clinic',
      phone: '9381194776',
      email: 'priya@gshealth.test',
      status: 'Available',
      nextAvailableSlots: const ['04:00 PM'],
      consultationFee: '₹700',
    );

    service.addTestDoctor(drNiharika);
    service.addTestDoctor(drKumar);
    service.addTestDoctor(drPriya);

    serverReferralsByDoctorId = {
      'dent-niharika': [
        {
          'id': 'ref-karthika-1',
          'displayReferralId': 'REF-0BFDB584',
          'referredPatientName': 'Karthika',
          'referredPatientMobile': '9492245321',
          'referrerName': 'Dr. Arjun Menon',
          'referrerPhone': '9000011111',
          'referrerType': 'Doctor',
          'requiredSpecialist': 'Neurology',
          'clinicalComplaint': 'Specialist referral consultation requested',
          'doctorId': 'dent-niharika',
          'doctorName': 'Dr. Niharika',
          'status': 'Pending',
          'referralDate': '2026-11-29T10:00:00.000Z',
        },
      ],
      'dent-kumar': [
        {
          'id': 'ref-ramesh-2',
          'displayReferralId': 'REF-CARDIO01',
          'referredPatientName': 'Ramesh',
          'referredPatientMobile': '9848011223',
          'referrerName': 'Sunrise Heart Clinic',
          'referrerPhone': '9000022222',
          'referrerType': 'Clinic',
          'requiredSpecialist': 'Cardiology',
          'clinicalComplaint': 'Chest pain evaluation',
          'doctorId': 'dent-kumar',
          'doctorName': 'Dr. Kumar',
          'status': 'Pending',
          'referralDate': '2026-11-30T11:00:00.000Z',
        },
      ],
      'dent-priya': [
        {
          'id': 'ref-meera-3',
          'displayReferralId': 'REF-DERM0001',
          'referredPatientName': 'Meera',
          'referredPatientMobile': '9848044556',
          'referrerName': 'Suresh Reddy',
          'referrerPhone': '9000033333',
          'referrerType': 'Patient',
          'requiredSpecialist': 'Dermatology',
          'clinicalComplaint': 'Persistent skin rash',
          'doctorId': 'dent-priya',
          'doctorName': 'Dr. Priya',
          'status': 'Accepted',
          'referralDate': '2026-12-01T12:00:00.000Z',
        },
      ],
    };

    // Simulate backend strict JWT scoping using the active authenticated session
    ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
      final sess = SessionService().currentSession;
      final activeDentistId = sess?.metadata['dentistId']?.toString() ?? '';
      return List<dynamic>.from(serverReferralsByDoctorId[activeDentistId] ?? const []);
    };
  });

  tearDown(() async {
    ApiService.debugFetchDoctorReferralsOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  Future<void> loginAsDoctor(DoctorModel doc) async {
    await SessionService().clearSession();
    await SessionService().saveSession(
      token: 'jwt-${doc.id}',
      role: 'Dentist',
      userId: doc.userId,
      email: doc.email,
      phone: doc.phone,
      name: doc.name,
      metadata: {
        'dentistId': doc.id,
        'userId': doc.userId,
        'specialty': doc.specialty,
      },
    );
    await service.syncDoctorReferralsFromApi();
  }

  testWidgets(
    'Dr. Niharika, Dr. Kumar, and Dr. Priya each see ONLY their own assigned referrals in Recent Referrals and View All without cross-doctor leaks',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Log in as Dr. Niharika (Neurology) -> sees ONLY Karthika
      await loginAsDoctor(drNiharika);
      expect(service.doctorReceivedPatientReferrals.length, 1);
      expect(service.doctorReceivedPatientReferrals.first.referredPatientName, 'Karthika');

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DentistTimelineScreen(initialTabIndex: 0)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Recent Referrals (1)'), findsOneWidget);
      expect(find.text('Karthika'), findsWidgets);
      expect(find.text('Referred By: Dr. Arjun Menon'), findsWidgets);
      expect(find.text('Ramesh'), findsNothing);
      expect(find.text('Meera'), findsNothing);

      // Open View All (Tab 2) -> verify consistent results for Dr. Niharika
      final viewAllBtn = find.byKey(const Key('doctor_view_all_referrals_btn'));
      await tester.ensureVisible(viewAllBtn);
      await tester.tap(viewAllBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Incoming Patient Referrals (1)'), findsOneWidget);
      expect(find.text('Karthika'), findsWidgets);
      expect(find.text('Ramesh'), findsNothing);
      expect(find.text('Meera'), findsNothing);
      expect(tester.takeException(), isNull);

      // 2. Switch to Dr. Kumar (Cardiology) -> session cache cleared, sees ONLY Ramesh
      await loginAsDoctor(drKumar);
      expect(service.doctorReceivedPatientReferrals.length, 1);
      expect(service.doctorReceivedPatientReferrals.first.referredPatientName, 'Ramesh');

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DentistTimelineScreen(key: ValueKey('doc-kumar'), initialTabIndex: 0)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Recent Referrals (1)'), findsOneWidget);
      expect(find.text('Ramesh'), findsWidgets);
      expect(find.text('Referred By: Sunrise Heart Clinic'), findsWidgets);
      expect(find.text('Karthika'), findsNothing);
      expect(find.text('Meera'), findsNothing);
      expect(tester.takeException(), isNull);

      // 3. Switch to Dr. Priya (Dermatology) -> sees ONLY Meera
      await loginAsDoctor(drPriya);
      expect(service.doctorReceivedPatientReferrals.length, 1);
      expect(service.doctorReceivedPatientReferrals.first.referredPatientName, 'Meera');

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DentistTimelineScreen(key: ValueKey('doc-priya'), initialTabIndex: 2)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Incoming Patient Referrals (1)'), findsOneWidget);
      expect(find.text('Meera'), findsWidgets);
      expect(find.text('Referred By: Suresh Reddy'), findsWidgets);
      expect(find.text('Karthika'), findsNothing);
      expect(find.text('Ramesh'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('Client getter strictly blocks referrals assigned to another doctor even if injected into memory', () async {
    await loginAsDoctor(drKumar);
    // Inject another doctor's referral (Karthika -> Dr. Niharika) into memory
    service.addTestDoctorReceivedReferral(
      PatientReferral(
        id: 'ref-foreign-karthika',
        referrerPatientId: 'usr-doc-referrer',
        referredPatientName: 'Karthika',
        referredPatientMobile: '9492245321',
        requiredSpecialist: 'Neurology',
        clinicalComplaint: 'Specialist referral consultation requested',
        doctorId: drNiharika.id,
        doctorName: drNiharika.name,
        status: 'Pending',
        referralDate: DateTime(2026, 11, 29),
      ),
    );

    final visibleToKumar = service.doctorReceivedPatientReferrals;
    expect(visibleToKumar.any((r) => r.referredPatientName == 'Karthika'), isFalse);
    expect(visibleToKumar.length, 1);
    expect(visibleToKumar.first.referredPatientName, 'Ramesh');
  });

  test('Switching from Doctor to Patient Anu clears stale doctor state and saves Anu as referring patient (not stale doctor)', () async {
    await loginAsDoctor(drKumar);
    expect(service.currentDoctor?.id, drKumar.id);

    // Switch directly to Patient Anu via saveSession (simulating account switch)
    await SessionService().saveSession(
      token: 'test-token-pat-anu',
      role: 'Patient',
      userId: 'pat-anu-001',
      email: 'anu@gshealth.test',
      name: 'Anu',
      phone: '9876501111',
    );
    expect(service.currentDoctor, isNull);
    expect(service.doctorReceivedPatientReferrals, isEmpty);

    Map<String, dynamic>? capturedPayload;
    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      capturedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {
          'id': 'ref-anu-to-sri',
          'referrerPatientId': payload['referrerPatientId'],
          'referrerName': 'Anu',
          'referrerType': 'Patient',
          'referredPatientName': payload['referredPatientName'],
          'referredPatientMobile': payload['referredPatientMobile'],
          'doctorId': payload['doctorId'],
          'requiredSpecialist': payload['requiredSpecialist'],
          'clinicalComplaint': payload['clinicalComplaint'],
          'status': 'Pending',
        },
      };
    };
    addTearDown(() => ApiService.debugCreateReferralPayloadOverride = null);

    final res = await service.submitPatientReferral(
      referredPatientName: 'Kiran',
      referredPatientMobile: '9876502222',
      referredPatientAge: '30',
      referredPatientGender: 'Male',
      referredPatientCity: 'Hyderabad',
      referredPatientPincode: '500081',
      referredPatientLocation: 'Madhapur',
      requiredSpecialist: 'Neurology',
      clinicalComplaint: 'Persistent headache',
      doctorId: drNiharika.id,
      doctorName: drNiharika.name,
    );

    expect(res['success'], isTrue);
    expect(capturedPayload, isNotNull);
    expect(capturedPayload!['referrerPatientId'], 'pat-anu-001');
    expect(capturedPayload!['doctorId'], drNiharika.id);
    expect(service.doctorReceivedPatientReferrals, isEmpty);
  });

  testWidgets('Doctor Dashboard referral card Delete button confirms and permanently removes referral', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final deletedIds = <String>[];
    ApiService.debugDeletePatientReferralOverride = (id) async {
      deletedIds.add(id);
      return {'success': true, 'deleted': true};
    };
    addTearDown(() => ApiService.debugDeletePatientReferralOverride = null);

    await loginAsDoctor(drNiharika);
    expect(service.doctorReceivedPatientReferrals.length, 1);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen(key: ValueKey('doc-del-test'), initialTabIndex: 2)),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final deleteBtn = find.byKey(const Key('doctor_requests_delete_referral_btn_ref-karthika-1'));
    expect(deleteBtn, findsOneWidget);
    await tester.ensureVisible(deleteBtn);
    await tester.tap(deleteBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final confirmBtn = find.byKey(const Key('confirm_delete_doctor_referral_ref-karthika-1'));
    expect(confirmBtn, findsOneWidget);
    await tester.tap(confirmBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(deletedIds, ['ref-karthika-1']);
    expect(service.doctorReceivedPatientReferrals, isEmpty);
    expect(find.text('Karthika'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
