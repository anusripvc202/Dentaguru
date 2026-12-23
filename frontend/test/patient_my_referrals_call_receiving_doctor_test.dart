import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final drRaghu = DoctorModel(
    id: 'doc-raghu-1',
    userId: 'user-raghu-1',
    clinicId: 'clinic-raghu-1',
    name: 'Dr. Raghu',
    specialty: 'Dermatology',
    qualification: 'MBBS, MD',
    experienceYears: 9,
    rating: 4.9,
    reviewCount: 25,
    clinicName: 'Raghu Hospital',
    city: 'Hyderabad',
    phone: '9876509999',
    clinicPhone: '9876509999',
    email: 'raghu@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹600',
  );

  final drNoPhone = DoctorModel(
    id: 'doc-nophone-2',
    userId: 'user-nophone-2',
    clinicId: 'clinic-raghu-1',
    name: 'Dr. Silent',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD',
    experienceYears: 6,
    rating: 4.7,
    reviewCount: 10,
    clinicName: 'Raghu Hospital',
    city: 'Hyderabad',
    phone: '',
    clinicPhone: '',
    email: 'silent@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['12:00 PM'],
    consultationFee: '₹700',
  );

  final raghuClinic = ClinicModel(
    id: 'clinic-raghu-1',
    clinicName: 'Raghu Hospital',
    phone: '9123450001',
    location: '6-2-65, Kakaji Colony',
    city: 'Hyderabad',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ReferredPatientsSheet.debugPhoneCallOverride = null;
    ApiService.debugFetchMyPatientReferralsOverride = null;
    ApiService.debugFetchReceivedPatientReferralsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;

    final service = PatientProblemService();
    service.currentDoctor = null;
    service.setDoctorsForTesting([drRaghu, drNoPhone]);
    service.setClinicsForTesting([raghuClinic]);
    await SessionService().saveSession(
      role: 'Patient',
      userId: 'pat-anu-1',
      name: 'anu',
      phone: '9063663180',
      email: 'anu@gshealth.test',
      token: 'test-token',
    );
  });

  tearDown(() async {
    ReferredPatientsSheet.debugPhoneCallOverride = null;
    ApiService.debugFetchMyPatientReferralsOverride = null;
    ApiService.debugFetchReceivedPatientReferralsOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    await SessionService().clearSession();
  });

  test('PatientReferral.fromJson resolves receivingDoctorId, destinationClinicId, and non-empty phones', () {
    final parsed = PatientReferral.fromJson({
      'id': 'ref-parse-1',
      'receivingDoctorId': 'doc-raghu-1',
      'destinationClinicId': 'clinic-raghu-1',
      'doctorPhone': '',
      'doctorClinicPhone': '+91 9876509999',
      'destinationClinicPhone': '',
      'clinicContactNumber': '+91 9123450001',
      'referredPatientName': 'anu',
      'referredPatientMobile': '9063663180',
      'referrerName': 'Dr. sri',
      'referrerPhone': '8985732916',
    });

    expect(parsed.doctorId, 'doc-raghu-1');
    expect(parsed.clinicId, 'clinic-raghu-1');
    expect(parsed.doctorPhone, '+91 9876509999');
    expect(parsed.destinationClinicPhone, '+91 9123450001');
  });

  testWidgets(
    'Patient My Referrals calls receiving doctor (Dr. Raghu) — NEVER patient (Anu) or referrer (Dr. Sri), handles clinic referral and missing number',
    (tester) async {
      tester.view.physicalSize = const Size(412, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final dialed = <String>[];
      ReferredPatientsSheet.debugPhoneCallOverride = (phone, label) async {
        dialed.add('$label:$phone');
        return true;
      };

      final service = PatientProblemService();
      final doctorReferralJson = {
        'id': 'ref-anu-raghu',
        'referralCode': 'REF-20261223-D1',
        'referredPatientId': 'pat-anu-1',
        'referredPatientName': 'anu',
        'referredPatientMobile': '9063663180',
        'referrerPatientId': 'doc-sri-1',
        'referrerName': 'Dr. sri',
        'referrerPhone': '8985732916',
        'referrerType': 'Doctor',
        'doctorId': 'doc-raghu-1',
        'doctorName': 'Dr. Raghu',
        'doctorSpecialty': 'Dermatology',
        'doctorClinicName': 'Raghu Hospital',
        'clinicId': 'clinic-raghu-1',
        'destinationClinicPhone': '9123450001',
        'doctorPhone': '', // Force lookup via receiving doctorId in allDoctors
        'clinicalComplaint': 'Specialist referral consultation requested',
        'status': 'Pending',
      };

      final clinicOnlyReferralJson = {
        'id': 'ref-anu-clinic',
        'referralCode': 'REF-20261223-C2',
        'referredPatientId': 'pat-anu-1',
        'referredPatientName': 'anu',
        'referredPatientMobile': '9063663180',
        'referrerPatientId': 'doc-sri-1',
        'referrerName': 'Dr. sri',
        'referrerPhone': '8985732916',
        'referrerType': 'Doctor',
        'destinationType': 'clinic',
        'doctorId': '',
        'clinicId': 'clinic-raghu-1',
        'doctorClinicName': 'Raghu Hospital',
        'destinationClinicName': 'Raghu Hospital',
        'destinationClinicPhone': '', // Force lookup via receiving clinicId in allClinics
        'clinicalComplaint': 'Clinic triage visit',
        'status': 'Pending',
      };

      final missingDocPhoneReferralJson = {
        'id': 'ref-anu-missing',
        'referralCode': 'REF-20261223-M3',
        'referredPatientId': 'pat-anu-1',
        'referredPatientName': 'anu',
        'referredPatientMobile': '9063663180',
        'referrerPatientId': 'doc-sri-1',
        'referrerName': 'Dr. sri',
        'referrerPhone': '8985732916',
        'referrerType': 'Doctor',
        'doctorId': 'doc-nophone-2',
        'doctorName': 'Dr. Silent',
        'doctorSpecialty': 'Cardiology',
        'doctorClinicName': 'Raghu Hospital',
        'clinicId': 'clinic-raghu-1',
        'destinationClinicPhone': '9123450001',
        'doctorPhone': '',
        'clinicalComplaint': 'Cardiology follow-up',
        'status': 'Pending',
      };

      ApiService.debugFetchMyPatientReferralsOverride = ({String? userId}) async => [];
      ApiService.debugFetchReceivedPatientReferralsOverride = ({
        String? patientId,
        String? patientPhone,
      }) async =>
          [
            doctorReferralJson,
            clinicOnlyReferralJson,
            missingDocPhoneReferralJson,
          ];
      await service.syncReferralsFromApi();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ReferredPatientsSheet(),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      // 1. Dr. Sri refers Anu to Dr. Raghu:
      //    - NO Call button beside Anu's phone or Dr. Sri's phone
      //    - Receiving doctor phone (+91 9876509999) shown beside Call button
      //    - Tapping Call dials Dr. Raghu (NOT Anu 9063663180, NOT Dr. Sri 8985732916, NOT clinic 9123450001)
      expect(find.byKey(const Key('referred_sheet_call_patient_ref-anu-raghu')), findsNothing);
      expect(find.byKey(const Key('referred_sheet_call_referrer_ref-anu-raghu')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('referred_sheet_card_ref-anu-raghu')),
          matching: find.text('Doctor Phone: +91 9876509999'),
        ),
        findsOneWidget,
      );

      final callRaghuBtn = find.byKey(const Key('referred_sheet_call_receiving_ref-anu-raghu'));
      expect(callRaghuBtn, findsOneWidget);
      await tester.tap(callRaghuBtn);
      await tester.pump();
      expect(dialed.last, equals('Dr. Raghu:9876509999'));

      // 2. Clinic-only referral (no assigned doctor): calls Raghu Hospital (9123450001)
      final callClinicBtn = find.byKey(const Key('referred_sheet_call_receiving_ref-anu-clinic'));
      await tester.ensureVisible(callClinicBtn);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const Key('referred_sheet_card_ref-anu-clinic')),
          matching: find.text('Clinic Phone: +91 9123450001'),
        ),
        findsOneWidget,
      );
      await tester.tap(callClinicBtn);
      await tester.pump();
      expect(dialed.last, equals('Raghu Hospital:9123450001'));

      // 3. Missing receiving doctor phone: displays fallback & disables Call button
      final missingCard = find.byKey(const Key('referred_sheet_card_ref-anu-missing'));
      await tester.ensureVisible(missingCard);
      await tester.pump();
      expect(
        find.descendant(
          of: missingCard,
          matching: find.text('Doctor phone not available'),
        ),
        findsOneWidget,
      );
      final disabledInk = tester.widget<InkWell>(
        find.byKey(const Key('referred_sheet_call_receiving_ref-anu-missing')),
      );
      expect(disabledInk.onTap, isNull);

      // Final safety assertion: patient phone & referrer phone were NEVER dialed
      expect(
        dialed.any((entry) => entry.contains('9063663180') || entry.contains('8985732916')),
        isFalse,
      );
    },
  );
}
