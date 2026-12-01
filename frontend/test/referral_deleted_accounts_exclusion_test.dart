import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final docSender = DoctorModel(
    id: 'doc-del-sender',
    userId: 'user-del-sender',
    name: 'Dr. Active Sender',
    specialty: 'General Medicine',
    qualification: 'MBBS, MD',
    experienceYears: 10,
    rating: 4.8,
    reviewCount: 20,
    clinicName: 'Sender Clinic',
    city: 'Hyderabad',
    phone: '9000000001',
    email: 'sender@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  final docActiveSpec = DoctorModel(
    id: 'doc-del-spec-active',
    userId: 'user-del-spec-active',
    name: 'Dr. Priya ActiveSpec',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD, DM',
    experienceYears: 12,
    rating: 4.9,
    reviewCount: 35,
    clinicName: 'Heart Care Clinic',
    city: 'Hyderabad',
    phone: '9000000011',
    email: 'spec.active@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹800',
  );

  final docDeletedSpec = DoctorModel(
    id: 'doc-del-spec-gone',
    userId: 'user-del-spec-gone',
    name: 'Dr. Vikram DeletedSpec',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD',
    experienceYears: 9,
    rating: 4.5,
    reviewCount: 10,
    clinicName: 'Old Heart Clinic',
    city: 'Hyderabad',
    phone: '9000000012',
    email: 'spec.deleted@gshealth.test',
    status: 'Available',
    isDeleted: true,
    accountStatus: 'DELETED',
    nextAvailableSlots: const ['12:00 PM'],
    consultationFee: '₹700',
  );

  final patActive = PatientProfile(
    id: 'pat-del-active',
    name: 'Aarav ActivePatient',
    phone: '9876501111',
    email: 'pat.active@gshealth.test',
    city: 'Hyderabad',
    pincode: '500081',
  );

  final patDeleted = PatientProfile(
    id: 'pat-del-gone',
    name: 'Bhavna DeletedPatient',
    phone: '9876502222',
    email: 'pat.deleted@gshealth.test',
    city: 'Hyderabad',
    pincode: '500081',
    isDeleted: true,
    accountStatus: 'DELETED',
  );

  final patTempDeactivated = PatientProfile(
    id: 'pat-del-deact',
    name: 'Charan TempDeactivated',
    phone: '9876504444',
    email: 'pat.deact@gshealth.test',
    city: 'Hyderabad',
    pincode: '500081',
    accountStatus: 'DEACTIVATED',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
  });

  group('Referral System — Deleted Account Exclusion & Historical Preservation', () {
    test('1. PatientProblemService excludes deleted doctors and deleted patients from referral lists, favourites, and submission', () async {
      final service = PatientProblemService();
      service.setDoctorsForTesting([docSender, docActiveSpec, docDeletedSpec]);
      service.setPatientsForTesting([patActive, patDeleted, patTempDeactivated]);
      service.currentDoctor = docSender;
      service.setDoctorOwnedPatientsForTesting(
        [patActive, patDeleted, patTempDeactivated],
        ownerDoctorId: docSender.id,
      );
      service.setDoctorFavouriteDoctorsForTesting(
        [docActiveSpec, docDeletedSpec],
        ownerDoctorId: docSender.userId,
      );

      // Deleted doctor must NOT appear in availableDoctors or doctorFavouriteDoctors
      expect(service.availableDoctors.map((d) => d.id), contains(docActiveSpec.id));
      expect(service.availableDoctors.map((d) => d.id), isNot(contains(docDeletedSpec.id)));
      expect(service.doctorFavouriteDoctors.map((d) => d.id), equals([docActiveSpec.id]));

      // Deleted patient must NOT appear in getDentistAssociatedPatients(), while active & temp-deactivated follow policy
      final associated = service.getDentistAssociatedPatients();
      expect(associated.map((p) => p.id), contains(patActive.id));
      expect(associated.map((p) => p.id), contains(patTempDeactivated.id));
      expect(associated.map((p) => p.id), isNot(contains(patDeleted.id)));

      // Direct submission guard blocks deleted doctor & deleted patient locally too
      final delDocRes = await service.submitPatientReferral(
        referredPatientId: patActive.id,
        referredPatientName: patActive.name,
        referredPatientMobile: patActive.phone,
        referredPatientAge: '32',
        referredPatientGender: 'Male',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500081',
        referredPatientLocation: 'Madhapur',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Checkup',
        doctorId: docDeletedSpec.id,
      );
      expect(delDocRes['success'], isFalse);
      expect(delDocRes['code'], equals('DOCTOR_ACCOUNT_DELETED'));

      final delPatRes = await service.submitPatientReferral(
        referredPatientId: patDeleted.id,
        referredPatientName: patDeleted.name,
        referredPatientMobile: patDeleted.phone,
        referredPatientAge: '29',
        referredPatientGender: 'Female',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500081',
        referredPatientLocation: 'Madhapur',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Checkup',
        doctorId: docActiveSpec.id,
      );
      expect(delPatRes['success'], isFalse);
      expect(delPatRes['code'], equals('PATIENT_ACCOUNT_DELETED'));
    });

    testWidgets(
      '2. Historical referrals remain visible and display "Account Deleted" badge when patient, doctor, or referrer account was deleted',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = PatientProblemService();
        service.setDoctorsForTesting([docActiveSpec]);
        service.currentDoctor = docActiveSpec;

        ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
          return [
            {
              'id': 'ref-hist-del-1',
              'referralCode': 'REF-HIST-001',
              'referrerPatientId': 'user-gone-doc',
              'referrerName': 'Dr. Past Colleague',
              'referrerPhone': '9000000055',
              'referrerType': 'Doctor',
              'referrerAccountDeleted': true,
              'referredPatientId': 'pat-del-gone',
              'referredPatientName': 'Bhavna DeletedPatient',
              'referredPatientMobile': '9876502222',
              'referredPatientAccountDeleted': true,
              'doctorId': docActiveSpec.id,
              'doctorName': docActiveSpec.name,
              'doctorAccountDeleted': false,
              'requiredSpecialist': 'Cardiology',
              'clinicalComplaint': 'Historical referral record',
              'status': 'Completed',
              'referralDate': '2026-11-10T10:00:00.000Z',
            },
          ];
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DentistTimelineScreen(initialTabIndex: 2),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        // Historical referral stays visible AND displays "Account Deleted" badges cleanly
        expect(find.byKey(const Key('doctor_requests_received_referral_card_ref-hist-del-1')), findsOneWidget);
        expect(find.byKey(const Key('doctor_requests_patient_deleted_badge_ref-hist-del-1')), findsOneWidget);
        expect(find.byKey(const Key('doctor_requests_referrer_deleted_badge_ref-hist-del-1')), findsOneWidget);
        expect(find.text('Account Deleted'), findsWidgets);
        expect(tester.takeException(), isNull);

        // ReferredPatientsSheet also shows Account Deleted badge for deleted doctor on historical referral
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
          return [
            {
              'id': 'ref-hist-doc-del',
              'referralCode': 'REF-HIST-002',
              'referrerPatientId': docSender.userId,
              'referrerName': docSender.name,
              'referrerType': 'Doctor',
              'referredPatientName': patActive.name,
              'referredPatientMobile': patActive.phone,
              'doctorId': docActiveSpec.id,
              'doctorName': 'Dr. Historical Gone',
              'doctorAccountDeleted': true,
              'requiredSpecialist': 'Cardiology',
              'clinicalComplaint': 'Historical doctor referral',
              'status': 'Accepted',
              'referralDate': '2026-11-11T10:00:00.000Z',
            },
          ];
        };
        await service.syncDoctorReferralsFromApi(doctorId: docActiveSpec.id);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ReferredPatientsSheet()),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byKey(const Key('referred_sheet_doctor_deleted_badge_ref-hist-doc-del')), findsOneWidget);
        expect(find.text('Account Deleted'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
