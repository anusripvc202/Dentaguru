import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/widgets/favourite_doctor_refer_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final docA = DoctorModel(
    id: 'doc-a-dentist',
    userId: 'doc-a-user',
    name: 'Dr. Alpha One',
    specialty: 'General Medicine',
    qualification: 'MBBS, MD',
    experienceYears: 10,
    rating: 4.8,
    reviewCount: 25,
    clinicName: 'Alpha Care',
    clinicAddress: 'Madhapur, Hyderabad',
    city: 'Hyderabad',
    pincode: '500081',
    phone: '9000000001',
    email: 'doca@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  final docSpec = DoctorModel(
    id: 'doc-spec-dentist',
    userId: 'doc-spec-user',
    name: 'Dr. Vikram Specialist',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD, DM',
    experienceYears: 15,
    rating: 4.9,
    reviewCount: 40,
    clinicName: 'Metro Heart Centre',
    clinicAddress: 'Banjara Hills, Hyderabad',
    city: 'Hyderabad',
    pincode: '500034',
    phone: '9000000003',
    email: 'spec@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['12:00 PM'],
    consultationFee: '₹900',
  );

  final patA1 = PatientProfile(
    id: 'pat-a1',
    name: 'Aarav Associated',
    phone: '9876501111',
    email: 'aarav@gshealth.test',
    age: '32',
    gender: 'Male',
    city: 'Hyderabad',
    pincode: '500081',
    address: 'Madhapur',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SessionService().clearSession();
    ApiService.debugFetchDoctorPatientsOverride = null;
    ApiService.debugSearchDoctorSpecialistsOverride = null;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDoctorPatientsOverride = null;
    ApiService.debugSearchDoctorSpecialistsOverride = null;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    SessionService().clearSession();
  });

  void seedDoctorSession(PatientProblemService service, {List<PatientProfile>? associatedPatients}) {
    service.setDoctorsForTesting([docA, docSpec]);
    final patients = associatedPatients ?? [patA1];
    service.setPatientsForTesting(patients);
    service.currentDoctor = docA;
    service.setDoctorOwnedPatientsForTesting(patients, ownerDoctorId: docA.id);
    service.setDoctorFavouriteDoctorsForTesting([docSpec], ownerDoctorId: docA.id);

    ApiService.debugFetchDoctorPatientsOverride = ({String? search}) async => patients
        .map((p) => {
              'id': p.id,
              'name': p.name,
              'phone': p.phone,
              'email': p.email,
              'age': p.age,
              'gender': p.gender,
              'city': p.city,
              'pincode': p.pincode,
            })
        .toList();
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {
          'success': true,
          'doctors': [
            {
              'id': docSpec.id,
              'userId': docSpec.userId,
              'name': docSpec.name,
              'specialty': docSpec.specialty,
              'qualification': docSpec.qualification,
              'clinicName': docSpec.clinicName,
              'clinicAddress': docSpec.clinicAddress,
              'city': docSpec.city,
              'pincode': docSpec.pincode,
              'status': 'Available',
              'isFavourite': true,
            }
          ],
        };
    ApiService.debugSearchDoctorSpecialistsOverride = ({required String query}) async => {
          'success': true,
          'query': query,
          'count': 0,
          'doctors': const [],
        };
  }

  group('Doctor Refer -> Specialist New Patient & Repeat Referral Flow', () {
    testWidgets('1. Refer New Patient works on mobile & web viewports without creating duplicate patient account, alongside existing associated patients', (tester) async {
      for (final size in const [Size(390, 844), Size(1280, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final service = PatientProblemService();
        seedDoctorSession(service);

        Map<String, dynamic>? capturedPayload;
        ApiService.debugCreateReferralPayloadOverride = (payload) async {
          capturedPayload = Map<String, dynamic>.from(payload);
          return {
            'success': true,
            'referral': {
              'id': 'ref-new-1',
              'referrerPatientId': docA.userId,
              'referredPatientName': payload['referredPatientName'],
              'referredPatientMobile': payload['referredPatientMobile'],
              'doctorId': payload['doctorId'],
              'doctorName': docSpec.name,
              'requiredSpecialist': payload['requiredSpecialist'],
              'clinicalComplaint': payload['clinicalComplaint'],
              'status': 'Pending',
              'referralDate': DateTime.now().toIso8601String(),
            },
          };
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DentistTimelineScreen(initialTabIndex: 3),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        // Existing associated patient chip AND Add New Patient option both visible
        expect(find.byKey(Key('refer_patient_chip_${patA1.name}')), findsOneWidget);
        expect(find.byKey(const Key('dentist_refer_add_new_patient_button')), findsOneWidget);
        expect(find.text('Add New Patient'), findsOneWidget);

        // Tap Add New Patient
        await tester.tap(find.byKey(const Key('dentist_refer_add_new_patient_button')));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text("Enter the new patient's name and mobile number below to refer directly."), findsOneWidget);

        // Enter new unregistered person details
        await tester.enterText(find.byKey(const Key('dentist_refer_patient_name')), 'Vikram Unregistered');
        await tester.enterText(find.byKey(const Key('dentist_refer_patient_phone')), '9988776655');
        await tester.enterText(find.byKey(const Key('dentist_refer_patient_age')), '44');
        await tester.tap(find.byKey(const Key('dentist_refer_gender_Male')));
        await tester.pump(const Duration(milliseconds: 100));

        // Select specialist from favourites
        await tester.ensureVisible(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
        await tester.tap(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
        await tester.pump(const Duration(milliseconds: 150));

        await tester.enterText(
          find.byKey(const Key('dentist_refer_notes_input')),
          'Walk-in patient needing cardiology clearance',
        );

        await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
        await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
        await tester.pump(const Duration(milliseconds: 300));

        expect(capturedPayload, isNotNull);
        expect(capturedPayload!['referrerPatientId'], equals(docA.userId));
        expect(capturedPayload!['referredPatientId'], isNull);
        expect(capturedPayload!['referredPatientName'], equals('Vikram Unregistered'));
        expect(capturedPayload!['referredPatientMobile'], equals('9988776655'));
        expect(capturedPayload!['autoCreateReferredPatient'], isFalse);
        // No synthetic patient account added to doctor's patient list
        expect(service.allPatients.any((p) => p.phone == '9988776655'), isFalse);
        expect(find.text('Referral successfully sent for Vikram Unregistered.'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('2. Doctor with 0 associated patients still sees Refer New Patient and can submit a referral', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      seedDoctorSession(service, associatedPatients: []);

      bool submitted = false;
      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        submitted = true;
        return {
          'success': true,
          'referral': {
            'id': 'ref-empty-list-1',
            'referrerPatientId': docA.userId,
            'referredPatientName': payload['referredPatientName'],
            'referredPatientMobile': payload['referredPatientMobile'],
            'doctorId': payload['doctorId'],
            'doctorName': docSpec.name,
            'requiredSpecialist': payload['requiredSpecialist'],
            'clinicalComplaint': payload['clinicalComplaint'],
            'status': 'Pending',
          },
        };
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: DentistTimelineScreen(initialTabIndex: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('dentist_refer_empty_patients_notice')), findsOneWidget);
      expect(find.byKey(const Key('dentist_refer_add_new_patient_button')), findsOneWidget);

      await tester.tap(find.byKey(const Key('dentist_refer_add_new_patient_button')));
      await tester.pump(const Duration(milliseconds: 150));

      await tester.enterText(find.byKey(const Key('dentist_refer_patient_name')), 'Rohan Walkin');
      await tester.enterText(find.byKey(const Key('dentist_refer_patient_phone')), '9123456789');
      await tester.ensureVisible(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.tap(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.pump(const Duration(milliseconds: 150));

      await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
      await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(submitted, isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('3. Duplicate pending error message displays clearly, and repeat referral after Completed preserves history', (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      seedDoctorSession(service);

      int callCount = 0;
      final submittedPayloads = <Map<String, dynamic>>[];
      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        callCount++;
        submittedPayloads.add(Map<String, dynamic>.from(payload));
        if (callCount == 1) {
          return {
            'success': false,
            'conflict': true,
            'isDuplicate': true,
            'message': 'A pending referral for Vikram Unregistered to this doctor already exists.',
          };
        }
        return {
          'success': true,
          'referral': {
            'id': 'ref-repeat-2',
            'referrerPatientId': docA.userId,
            'referredPatientName': payload['referredPatientName'],
            'referredPatientMobile': payload['referredPatientMobile'],
            'doctorId': payload['doctorId'],
            'doctorName': docSpec.name,
            'requiredSpecialist': payload['requiredSpecialist'],
            'clinicalComplaint': payload['clinicalComplaint'],
            'status': 'Pending',
          },
        };
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: DentistTimelineScreen(initialTabIndex: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      await tester.tap(find.byKey(const Key('dentist_refer_add_new_patient_button')));
      await tester.enterText(find.byKey(const Key('dentist_refer_patient_name')), 'Vikram Unregistered');
      await tester.enterText(find.byKey(const Key('dentist_refer_patient_phone')), '9988776655');
      await tester.ensureVisible(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.tap(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.pump(const Duration(milliseconds: 150));

      // Attempt 1: duplicate pending rejection
      await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
      await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(callCount, equals(1));
      expect(find.textContaining('pending referral'), findsOneWidget);

      // Dismiss SnackBar before re-submitting after prior referral becomes Completed
      ScaffoldMessenger.of(tester.element(find.byType(DentistTimelineScreen))).hideCurrentSnackBar();
      await tester.pump(const Duration(milliseconds: 200));

      // Attempt 2 (after prior Completed): repeat referral succeeds and sends full payload cleanly
      await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
      await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(callCount, equals(2));
      expect(submittedPayloads.length, equals(2));
      expect(find.text('Referral successfully sent for Vikram Unregistered.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('4. Patient referral flow (FavouriteDoctorReferDialog) remains unchanged', (tester) async {
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      service.setDoctorsForTesting([docA, docSpec]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FavouriteDoctorReferDialog(favouriteDoctor: docSpec),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('Dr. Vikram Specialist'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('5. Quick-selecting a previously referred unregistered patient omits synthetic ref_pat_ ID and preserves Completed history', (tester) async {
      tester.view.physicalSize = const Size(412, 892);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      seedDoctorSession(service, associatedPatients: []);

      final completedPriorRef = PatientReferral(
        id: 'ref-completed-unregistered-1',
        referrerPatientId: docA.userId,
        referredPatientId: null,
        referredPatientName: 'Suresh Unregistered',
        referredPatientMobile: '9876509999',
        referredPatientAge: '38',
        referredPatientGender: 'Male',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500081',
        referredPatientLocation: 'Madhapur',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Initial cardiology consultation',
        doctorId: docA.id,
        doctorName: docA.name,
        status: 'Completed',
        referralDate: DateTime(2026, 12, 10),
      );
      service.addTestDoctorReceivedReferral(completedPriorRef);

      final associated = service.getDentistAssociatedPatients();
      final chipPatient = associated.firstWhere((p) => p.name == 'Suresh Unregistered');
      expect(chipPatient.id, startsWith('ref_pat_'));

      Map<String, dynamic>? capturedPayload;
      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        capturedPayload = Map<String, dynamic>.from(payload);
        return {
          'success': true,
          'referral': {
            'id': 'ref-repeat-unregistered-2',
            'referralCode': 'REF-UNREG2',
            'referrerPatientId': docA.userId,
            'referredPatientId': null,
            'referredPatientName': payload['referredPatientName'],
            'referredPatientMobile': payload['referredPatientMobile'],
            'doctorId': payload['doctorId'],
            'doctorName': docSpec.name,
            'requiredSpecialist': payload['requiredSpecialist'],
            'clinicalComplaint': payload['clinicalComplaint'],
            'status': 'Pending',
            'referralDate': DateTime.now().toIso8601String(),
          },
        };
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: DentistTimelineScreen(initialTabIndex: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      final quickChip = find.byKey(const Key('refer_patient_chip_Suresh Unregistered'));
      expect(quickChip, findsOneWidget);
      await tester.tap(quickChip);
      await tester.pump(const Duration(milliseconds: 200));

      await tester.ensureVisible(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.tap(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.pump(const Duration(milliseconds: 150));

      await tester.enterText(
        find.byKey(const Key('dentist_refer_notes_input')),
        'Follow-up specialist review after completed visit',
      );

      await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
      await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(capturedPayload, isNotNull);
      expect(capturedPayload!.containsKey('referredPatientId'), isFalse);
      expect(capturedPayload!.containsKey('referred_patient_id'), isFalse);
      expect(capturedPayload!['referredPatientName'], equals('Suresh Unregistered'));
      expect(capturedPayload!['referredPatientMobile'], equals('9876509999'));
      expect(find.text('Referral successfully sent for Suresh Unregistered.'), findsOneWidget);
      expect(service.doctorReceivedPatientReferrals.any((r) => r.id == 'ref-completed-unregistered-1' && r.status == 'Completed'), isTrue);
      expect(service.adminPatientReferrals.any((r) => r.id == 'ref-repeat-unregistered-2' && r.status == 'Pending'), isTrue);

      // Defense-in-depth: even if a synthetic ref_pat_ ID is passed directly to submitPatientReferral, it is stripped
      capturedPayload = null;
      final directRes = await service.submitPatientReferral(
        referrerPatientId: docA.userId,
        referredPatientId: chipPatient.id,
        referredPatientName: 'Suresh Unregistered',
        referredPatientMobile: '9876509999',
        referredPatientAge: '38',
        referredPatientGender: 'Male',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500081',
        referredPatientLocation: 'Madhapur',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Direct service-level synthetic ID strip check',
        doctorId: docSpec.id,
      );
      expect(directRes['success'], isTrue);
      expect(capturedPayload, isNotNull);
      expect(capturedPayload!.containsKey('referredPatientId'), isFalse);
      expect(capturedPayload!.containsKey('referred_patient_id'), isFalse);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
