import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/widgets/refer_patient_flow_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final docA = DoctorModel(
    id: 'doc-iso-a',
    userId: 'user-iso-a',
    name: 'Dr. Alpha One',
    specialty: 'General Medicine',
    qualification: 'MBBS, MD',
    experienceYears: 10,
    rating: 4.8,
    reviewCount: 25,
    clinicName: 'Alpha Care Clinic',
    city: 'Hyderabad',
    phone: '9000000001',
    email: 'doca@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  final docB = DoctorModel(
    id: 'doc-iso-b',
    userId: 'user-iso-b',
    name: 'Dr. Beta Two',
    specialty: 'Dermatology',
    qualification: 'MBBS, MD',
    experienceYears: 8,
    rating: 4.7,
    reviewCount: 15,
    clinicName: 'Beta Skin Clinic',
    city: 'Bengaluru',
    phone: '9000000002',
    email: 'docb@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹600',
  );

  final docSpec = DoctorModel(
    id: 'doc-iso-spec',
    userId: 'user-iso-spec',
    name: 'Dr. Specialist Heart',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD, DM',
    experienceYears: 14,
    rating: 4.9,
    reviewCount: 40,
    clinicName: 'Metro Heart Centre',
    city: 'Hyderabad',
    phone: '9000000003',
    email: 'spec@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['12:00 PM'],
    consultationFee: '₹800',
  );

  final docSpec2 = DoctorModel(
    id: 'doc-iso-spec-2',
    userId: 'user-iso-spec-2',
    name: 'Dr. Priya Ortho',
    specialty: 'Orthopedics',
    qualification: 'MBBS, MS Ortho',
    experienceYears: 11,
    rating: 4.8,
    reviewCount: 30,
    clinicName: 'Apex Ortho Clinic',
    clinicAddress: 'Bandra West',
    city: 'Mumbai',
    phone: '9000000004',
    email: 'spec2@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['01:00 PM'],
    consultationFee: '₹700',
  );

  final patA1 = PatientProfile(
    id: 'pat-iso-a1',
    name: 'Aarav AlphaPatient',
    phone: '9876501111',
    email: 'a1@gshealth.test',
    age: '32',
    gender: 'Male',
    city: 'Hyderabad',
    pincode: '500081',
  );

  final patB1 = PatientProfile(
    id: 'pat-iso-b1',
    name: 'Bhavna BetaPatient',
    phone: '9876502222',
    email: 'b1@gshealth.test',
    age: '29',
    gender: 'Female',
    city: 'Bengaluru',
    pincode: '560038',
  );

  final patShared = PatientProfile(
    id: 'pat-iso-shared',
    name: 'Charan SharedPatient',
    phone: '9876503333',
    email: 'shared@gshealth.test',
    age: '41',
    gender: 'Male',
    city: 'Hyderabad',
    pincode: '500034',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchDoctorPatientsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
    ApiService.debugSearchDoctorSpecialistsOverride = null;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugAddDoctorFavouriteDoctorOverride = null;
    ApiService.debugRemoveDoctorFavouriteDoctorOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDoctorPatientsOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
    ApiService.debugSearchDoctorSpecialistsOverride = null;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugAddDoctorFavouriteDoctorOverride = null;
    ApiService.debugRemoveDoctorFavouriteDoctorOverride = null;
  });

  group('Doctor Dashboard -> Refer to a Specialist Patient Isolation, Search-Based Specialists & Per-Doctor Favourites', () {
    test('1. PatientProblemService strictly isolates Doctor A vs Doctor B associated patients and per-doctor favourite specialists', () {
      final service = PatientProblemService();
      service.setDoctorsForTesting([docA, docB, docSpec, docSpec2]);
      service.setPatientsForTesting([patA1, patB1, patShared]);

      // Logged in as Doctor A
      service.currentDoctor = docA;
      service.setDoctorOwnedPatientsForTesting([patA1, patShared], ownerDoctorId: docA.id);
      service.setDoctorFavouriteDoctorsForTesting([docSpec], ownerDoctorId: docA.userId);
      final docAPatients = service.getDentistAssociatedPatients();
      expect(docAPatients.map((p) => p.id), containsAll([patA1.id, patShared.id]));
      expect(docAPatients.map((p) => p.id), isNot(contains(patB1.id)));
      expect(service.doctorFavouriteDoctors.map((d) => d.id), equals([docSpec.id]));

      // Switch to Doctor B -> Doctor A's cached patients & favourites must NEVER bleed into Doctor B
      service.currentDoctor = docB;
      expect(service.getDentistAssociatedPatients().map((p) => p.id), isNot(contains(patA1.id)));
      expect(service.doctorFavouriteDoctors, isEmpty);

      service.setDoctorOwnedPatientsForTesting([patB1, patShared], ownerDoctorId: docB.id);
      service.setDoctorFavouriteDoctorsForTesting([docSpec2], ownerDoctorId: docB.userId);
      final docBPatients = service.getDentistAssociatedPatients();
      expect(docBPatients.map((p) => p.id), containsAll([patB1.id, patShared.id]));
      expect(docBPatients.map((p) => p.id), isNot(contains(patA1.id)));
      expect(service.doctorFavouriteDoctors.map((d) => d.id), equals([docSpec2.id]));
    });

    testWidgets('2. Doctor Dashboard Refer to a Specialist tab hides all doctors by default, shows exact search placeholder, renders per-doctor Favourite Doctors, searches specialists, and confirms referral summary', (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      service.setDoctorsForTesting([docA, docB, docSpec, docSpec2]);
      // Deliberately place Doctor B's patient in allPatients to prove it NEVER leaks into Doctor A's Refer tab!
      service.setPatientsForTesting([patA1, patB1, patShared]);
      service.currentDoctor = docA;
      service.setDoctorOwnedPatientsForTesting([patA1, patShared], ownerDoctorId: docA.id);
      service.setDoctorFavouriteDoctorsForTesting([docSpec], ownerDoctorId: docA.userId);

      ApiService.debugFetchDoctorPatientsOverride = ({String? search}) async {
        return [
          {
            'id': patA1.id,
            'name': patA1.name,
            'phone': patA1.phone,
            'email': patA1.email,
            'age': patA1.age,
            'gender': patA1.gender,
            'city': patA1.city,
            'pincode': patA1.pincode,
          },
          {
            'id': patShared.id,
            'name': patShared.name,
            'phone': patShared.phone,
            'email': patShared.email,
            'age': patShared.age,
            'gender': patShared.gender,
            'city': patShared.city,
            'pincode': patShared.pincode,
          },
        ];
      };

      ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async {
        return {
          'success': true,
          'doctorIds': [docSpec.id],
          'doctors': [
            {
              'id': docSpec.id,
              'userId': docSpec.userId,
              'name': docSpec.name,
              'specialty': docSpec.specialty,
              'qualification': docSpec.qualification,
              'clinicName': docSpec.clinicName,
              'city': docSpec.city,
              'status': 'Available',
              'isFavourite': true,
            },
          ],
        };
      };

      ApiService.debugSearchDoctorSpecialistsOverride = ({required String query}) async {
        final q = query.toLowerCase();
        if (q.contains('error')) {
          return {'success': false, 'doctors': const [], 'message': 'Search service temporarily unavailable.'};
        }
        final all = [docSpec, docSpec2];
        final matches = all.where((d) {
          final hay = '${d.name} ${d.specialty} ${d.clinicName} ${d.clinicAddress} ${d.city}'.toLowerCase();
          return hay.contains(q);
        }).map((d) => {
              'id': d.id,
              'userId': d.userId,
              'name': d.name,
              'specialty': d.specialty,
              'qualification': d.qualification,
              'clinicName': d.clinicName,
              'clinicAddress': d.clinicAddress,
              'city': d.city,
              'status': 'Available',
            }).toList();
        return {'success': true, 'query': query, 'count': matches.length, 'doctors': matches};
      };

      String? submittedDoctorId;
      String? submittedPatientMobile;
      ApiService.debugCreatePatientReferralOverride = ({
        required String referredPatientName,
        required String referredPatientMobile,
        required String doctorId,
        String? referrerPatientId,
      }) async {
        submittedDoctorId = doctorId;
        submittedPatientMobile = referredPatientMobile;
        return {
          'success': true,
          'referral': {
            'id': 'ref-doc-a-ok-1',
            'referredPatientName': referredPatientName,
            'referredPatientMobile': referredPatientMobile,
            'doctorId': doctorId,
            'status': 'Pending',
          },
        };
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: DentistTimelineScreen(initialTabIndex: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      // 1. Doctor A's own patients appear; Doctor B's patient NEVER appears
      expect(find.byKey(Key('refer_patient_chip_${patA1.name}')), findsOneWidget);
      expect(find.byKey(Key('refer_patient_chip_${patShared.name}')), findsOneWidget);
      expect(find.byKey(Key('refer_patient_chip_${patB1.name}')), findsNothing);
      expect(find.textContaining(patB1.name), findsNothing);

      // 2. Specialist search bar has the exact placeholder and hides all doctors by default
      expect(find.text('Search specialist by doctor name, speciality, or clinic'), findsOneWidget);
      expect(find.byKey(const Key('dentist_refer_specialist_empty_search')), findsOneWidget);
      expect(find.byKey(Key('dentist_refer_doctor_${docSpec2.id}')), findsNothing);

      // 3. Separate Favourite Doctors section displays ONLY Doctor A's favourite (docSpec) and allows selecting without searching!
      expect(find.byKey(const Key('dentist_refer_favourites_section')), findsOneWidget);
      expect(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')), findsOneWidget);
      expect(find.byKey(Key('dentist_refer_fav_card_${docSpec2.id}')), findsNothing);

      // Select Doctor A's patient + favourite doctor directly without searching -> Referral Summary populates!
      await tester.tap(find.byKey(Key('refer_patient_chip_${patA1.name}')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.ensureVisible(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.tap(find.byKey(Key('dentist_refer_fav_card_${docSpec.id}')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('dentist_refer_summary_card')), findsOneWidget);

      // 4. Search by clinic/speciality displays matching specialist (docSpec2)
      await tester.ensureVisible(find.byKey(const Key('dentist_refer_search_input')));
      await tester.enterText(find.byKey(const Key('dentist_refer_search_input')), 'Apex Ortho');
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(Key('dentist_refer_doctor_${docSpec2.id}')), findsOneWidget);

      // 5. No-results & error states render cleanly
      await tester.enterText(find.byKey(const Key('dentist_refer_search_input')), 'NonExistentSpecialtyXYZ');
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const Key('dentist_refer_specialist_no_results')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('dentist_refer_search_input')), 'error');
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byKey(const Key('dentist_refer_specialist_error')), findsOneWidget);

      // Clear search and submit referral for selected authorized patient + favourite specialist
      await tester.tap(find.byKey(const Key('dentist_refer_search_clear')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.ensureVisible(find.byKey(const Key('dentist_send_referral_button')));
      await tester.tap(find.byKey(const Key('dentist_send_referral_button')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(submittedDoctorId, equals(docSpec.id));
      expect(submittedPatientMobile, equals(patA1.phone));
      expect(tester.takeException(), isNull);

      // Dispose DentistTimelineScreen cleanly so its periodic sync timer cancels before test exit
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });

    testWidgets('3. ReferPatientFlowDialog in Doctor mode shows ONLY logged-in doctor patients and hides manual bypass card', (tester) async {
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      service.setDoctorsForTesting([docA, docB, docSpec]);
      service.setPatientsForTesting([patA1, patB1, patShared]);
      service.currentDoctor = docB;
      service.setDoctorOwnedPatientsForTesting([patB1], ownerDoctorId: docB.id);

      ApiService.debugFetchDoctorPatientsOverride = ({String? search}) async {
        return [
          {
            'id': patB1.id,
            'name': patB1.name,
            'phone': patB1.phone,
            'email': patB1.email,
            'age': patB1.age,
            'gender': patB1.gender,
            'city': patB1.city,
            'pincode': patB1.pincode,
          },
        ];
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ReferPatientFlowDialog(isDentistMode: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Doctor B sees ONLY Patient B1 (NEVER Patient A1) and cannot bypass via "+ Enter New Patient Details"
      expect(find.textContaining(patB1.name), findsWidgets);
      expect(find.textContaining(patA1.name), findsNothing);
      expect(find.text('+ Enter New Patient Details'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Refer to a specialist handles multiple patients with identical names without duplicate key crash', (tester) async {
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final raghuOne = PatientProfile(
        id: 'pat-raghu-1',
        name: 'Raghu',
        phone: '9876541111',
        email: 'raghu1@gshealth.test',
        age: '30',
        gender: 'Male',
        city: 'Hyderabad',
      );
      final raghuTwo = PatientProfile(
        id: 'pat-raghu-2',
        name: 'Raghu',
        phone: '9876542222',
        email: 'raghu2@gshealth.test',
        age: '35',
        gender: 'Male',
        city: 'Warangal',
      );

      final service = PatientProblemService();
      service.setDoctorsForTesting([docA, docSpec]);
      service.setPatientsForTesting([raghuOne, raghuTwo]);
      service.currentDoctor = docA;
      service.setDoctorOwnedPatientsForTesting([raghuOne, raghuTwo], ownerDoctorId: docA.id);

      ApiService.debugFetchDoctorPatientsOverride = ({String? search}) async {
        return [
          {
            'id': raghuOne.id,
            'name': raghuOne.name,
            'phone': raghuOne.phone,
            'email': raghuOne.email,
            'age': raghuOne.age,
            'gender': raghuOne.gender,
            'city': raghuOne.city,
          },
          {
            'id': raghuTwo.id,
            'name': raghuTwo.name,
            'phone': raghuTwo.phone,
            'email': raghuTwo.email,
            'age': raghuTwo.age,
            'gender': raghuTwo.gender,
            'city': raghuTwo.city,
          },
        ];
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: DentistTimelineScreen(initialTabIndex: 3),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('refer_patient_chip_Raghu')), findsOneWidget);
      expect(find.byKey(const Key('refer_patient_chip_Raghu_1')), findsOneWidget);
      expect(find.text('Raghu (••1111)'), findsOneWidget);
      expect(find.text('Raghu (••2222)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('refer_patient_chip_Raghu_1')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('9876542222'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
