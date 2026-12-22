import 'package:dentaguru/core/l10n/patient_locale_service.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final clinicA = ClinicModel(
    id: 'clinic-a',
    userId: 'clinic-u-a',
    clinicName: 'Alpha Dental Care',
    location: 'Banjara Hills',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000000001',
    services: const ['Cardiology', 'Dentistry'],
    verified: true,
    verificationStatus: 'APPROVED',
  );

  final clinicB = ClinicModel(
    id: 'clinic-b',
    userId: 'clinic-u-b',
    clinicName: 'Beta Smile Hospital',
    location: 'Indiranagar',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    district: 'Bengaluru Urban',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9000000002',
    services: const ['Orthodontics', 'Dentistry'],
    verified: true,
    verificationStatus: 'APPROVED',
  );

  final clinicC = ClinicModel(
    id: 'clinic-c',
    userId: 'clinic-u-c',
    clinicName: 'Gamma Empty Clinic',
    location: 'Gachibowli',
    clinicAddress: 'Cyber Towers Road',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500032',
    phone: '9000000003',
    services: const ['General Medicine'],
    verified: true,
    verificationStatus: 'APPROVED',
  );

  final docA = DoctorModel(
    id: 'doc-a',
    userId: 'doc-u-a',
    clinicId: 'clinic-a',
    name: 'Dr. Aarav Reddy',
    specialty: 'Cardiology',
    qualification: 'MD Cardiology',
    experienceYears: 10,
    rating: 4.8,
    reviewCount: 25,
    clinicName: 'Alpha Dental Care',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000000001',
    email: 'aarav@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
    verificationStatus: 'APPROVED',
  );

  final docB = DoctorModel(
    id: 'doc-b',
    userId: 'doc-u-b',
    clinicId: 'clinic-b',
    name: 'Dr. Bhavna Nair',
    specialty: 'Orthodontics',
    qualification: 'MDS Orthodontics',
    experienceYears: 8,
    rating: 4.7,
    reviewCount: 18,
    clinicName: 'Beta Smile Hospital',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9000000002',
    email: 'bhavna@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹500',
    verificationStatus: 'APPROVED',
  );

  // Multi-clinic doctor: primary clinic is Clinic A, also associated with Clinic B
  final docMulti = DoctorModel(
    id: 'doc-multi',
    userId: 'doc-u-multi',
    clinicId: 'clinic-a',
    name: 'Dr. Meera Multi',
    specialty: 'Dentistry',
    qualification: 'BDS, MDS',
    experienceYears: 12,
    rating: 4.9,
    reviewCount: 44,
    clinicName: 'Alpha Dental Care',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000000001',
    email: 'meera@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['12:00 PM'],
    consultationFee: '₹600',
    verificationStatus: 'APPROVED',
    associatedClinics: const [
      {'clinicId': 'clinic-a', 'clinicName': 'Alpha Dental Care'},
      {'clinicId': 'clinic-b', 'clinicName': 'Beta Smile Hospital'},
    ],
  );

  // Same clinic name as Clinic A, DIFFERENT clinic ID — MUST NOT match Clinic A!
  final docNameSpoof = DoctorModel(
    id: 'doc-spoof',
    userId: 'doc-u-spoof',
    clinicId: 'clinic-other',
    name: 'Dr. Unrelated SameName',
    specialty: 'Cardiology',
    qualification: 'MD',
    experienceYears: 6,
    rating: 4.5,
    reviewCount: 9,
    clinicName: 'Alpha Dental Care',
    clinicAddress: 'Other City',
    city: 'Pune',
    state: 'Maharashtra',
    pincode: '411001',
    phone: '9000000099',
    email: 'spoof@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['01:00 PM'],
    consultationFee: '₹400',
    verificationStatus: 'APPROVED',
  );

  final docGlobal = DoctorModel(
    id: 'doc-global',
    userId: 'doc-u-global',
    clinicId: 'clinic-z',
    name: 'Dr. Global Specialist',
    specialty: 'Neurology',
    qualification: 'DM Neurology',
    experienceYears: 15,
    rating: 4.9,
    reviewCount: 50,
    clinicName: 'Zeta Neuro Clinic',
    clinicAddress: 'Jubilee Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500033',
    phone: '9000000088',
    email: 'global@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['02:00 PM'],
    consultationFee: '₹700',
    verificationStatus: 'APPROVED',
  );

  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      if (clinicId == 'clinic-a') {
        return [docA.toJson(), docMulti.toJson()];
      }
      if (clinicId == 'clinic-b') {
        return [docB.toJson(), docMulti.toJson()];
      }
      if (clinicId == 'clinic-c') {
        return const [];
      }
      return const [];
    };
    ApiService.debugSearchReferralTargetsOverride = ({
      required String query,
      String specialty = '',
    }) async {
      return {'success': true, 'doctors': const [], 'clinics': const []};
    };
    ApiService.debugCreateReferralPayloadOverride = null;

    service = PatientProblemService();
    service.currentPatient = PatientProfile(
      id: 'pat-1',
      name: 'Test Patient',
      email: 'patient@gshealth.test',
      phone: '9888800000',
    );
    service.setClinicsForTesting([clinicA, clinicB, clinicC]);
    service.setDoctorsForTesting([docA, docB, docMulti, docNameSpoof, docGlobal]);
  });

  tearDown(() {
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDentistsOverride = null;
    ApiService.debugSearchReferralTargetsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  testWidgets('1 & 9. Preselected Clinic A shows ONLY Clinic A & multi-clinic doctors (excludes Clinic B, global, and name-only spoof)', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicA)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('SELECTED CLINIC'), findsOneWidget);
    expect(find.text('Doctors at Alpha Dental Care (2)'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-multi')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-global')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-spoof')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. Preselected Clinic B shows ONLY Clinic B & multi-clinic doctors', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicB)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Doctors at Beta Smile Hospital (2)'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-multi')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-global')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Search within selected Clinic A filters strictly inside Clinic A and blocks remote Clinic B results', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    ApiService.debugSearchReferralTargetsOverride = ({
      required String query,
      String specialty = '',
    }) async {
      // Simulate backend returning global doctors from another clinic
      return {
        'success': true,
        'doctors': [docB.toJson(), docGlobal.toJson(), docA.toJson()],
        'clinics': const [],
      };
    };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicA)),
      ),
    );
    await tester.pumpAndSettle();

    final searchBox = find.byKey(const ValueKey('referral_doctor_search_input'));
    // Search by name matching Dr. Aarav (in Clinic A)
    await tester.enterText(searchBox, 'Aarav');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-global')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-multi')), findsNothing);

    // Search for Clinic B doctor name while Clinic A is selected -> zero doctors shown
    await tester.enterText(searchBox, 'Bhavna');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('referral_clinic_no_doctors')), findsOneWidget);
    expect(find.text('No doctors available in this clinic.'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('4. Switching Clinic A -> Change Clinic -> Clinic B hides other clinics while locked, clears non-Clinic-B doctor, and refreshes list to Clinic B', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicA)),
      ),
    );
    await tester.pumpAndSettle();

    // While locked to preselected Clinic A, Clinic B MUST be hidden
    expect(find.byKey(const Key('referral_clinic_result_clinic-b')), findsNothing);
    expect(find.text('SELECTED CLINIC'), findsOneWidget);

    // Select Dr. Aarav (only in Clinic A)
    final docACard = find.byKey(const Key('referral_doctor_result_doc-a'));
    await tester.ensureVisible(docACard);
    await tester.tap(docACard);
    await tester.pumpAndSettle();
    expect(find.text('SELECTED DOCTOR'), findsOneWidget);

    // Intentionally unlock via Change Clinic button -> Clinic B appears
    final changeClinicBtn = find.byKey(const Key('patient_refer_change_clinic_btn'));
    await tester.ensureVisible(changeClinicBtn);
    await tester.tap(changeClinicBtn);
    await tester.pumpAndSettle();

    // Switch to Clinic B
    final clinicBCard = find.byKey(const Key('referral_clinic_result_clinic-b'));
    await tester.ensureVisible(clinicBCard);
    await tester.tap(clinicBCard);
    await tester.pumpAndSettle();

    // Dr. Aarav must be cleared; Selected Clinic becomes Beta Smile Hospital; only Clinic B doctors shown
    expect(find.text('SELECTED CLINIC'), findsOneWidget);
    expect(find.text('Doctors at Beta Smile Hospital (2)'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-multi')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('5. Clinic with no doctors displays exact empty message without falling back to other clinics', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicC)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Doctors at Gamma Empty Clinic (0)'), findsOneWidget);
    expect(find.text('No doctors available in this clinic.'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);
    expect(find.byKey(const Key('referral_doctor_result_doc-global')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('6 & 7. No specific doctor/clinic option and clearing clinic restore global doctor discovery', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicA)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);

    // Scenario 7: Clear selected preselected clinic via Change Clinic button
    await tester.tap(find.byKey(const Key('patient_refer_change_clinic_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Doctors (5)'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-a')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsOneWidget);

    // Re-select Clinic A then tap "No specific doctor or clinic" (Scenario 6)
    final clinicACard = find.byKey(const Key('referral_clinic_result_clinic-a'));
    await tester.ensureVisible(clinicACard);
    await tester.tap(clinicACard);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('referral_doctor_result_doc-b')), findsNothing);

    final noSpecificOption = find.byKey(const Key('referral_no_specific_doctor_option'));
    await tester.ensureVisible(noSpecificOption);
    await tester.tap(noSpecificOption);
    await tester.pumpAndSettle();
    // Existing behavior defaults specialty to General Physician / MBBS; verify clinic box is gone
    expect(find.byKey(const Key('referral_clinic_associated_doctors_section')), findsNothing);
    // Selecting "All Specialties" restores all global doctors across every clinic
    final allChip = find.byKey(const Key('referral_specialty_chip_All'));
    await tester.ensureVisible(allChip);
    await tester.tap(allChip);
    await tester.pumpAndSettle();
    expect(find.text('Doctors (5)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('8. Referral submission with preselected clinic + selected clinic doctor sends correct clinicId and doctorId', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Map<String, dynamic>? submittedPayload;
    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      submittedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {
          'id': 'ref-clinic-doc-1',
          'referrerPatientId': 'pat-1',
          'referredPatientName': payload['referredPatientName'],
          'referredPatientMobile': payload['referredPatientMobile'],
          'requiredSpecialist': payload['requiredSpecialist'],
          'clinicalComplaint': payload['clinicalComplaint'],
          'clinicId': payload['clinicId'],
          'doctorId': payload['doctorId'],
          'doctorName': payload['doctorName'],
          'status': 'Pending',
        },
      };
    };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: ReferAFriendScreen(preselectedClinic: clinicA)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('referral_friend_name_input')), 'Rohan Mehta');
    await tester.enterText(find.byKey(const ValueKey('referral_friend_mobile_input')), '9876543210');

    final multiDocCard = find.byKey(const Key('referral_doctor_result_doc-multi'));
    await tester.ensureVisible(multiDocCard);
    await tester.tap(multiDocCard);
    await tester.pumpAndSettle();

    final sendBtn = find.byKey(const ValueKey('referral_send_button'));
    await tester.ensureVisible(sendBtn);
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('referral_confirm_submit_button')));
    await tester.pumpAndSettle();

    expect(submittedPayload, isNotNull);
    expect(submittedPayload!['clinicId'], equals('clinic-a'));
    expect(submittedPayload!['doctorId'], equals('doc-multi'));
    expect(submittedPayload!['doctorClinicName'], equals('Alpha Dental Care'));
    expect(find.text(PatientLocaleService().t('referral_sent_title')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('10. MyFavouriteClinicsScreen -> Refer Friend on Raghu Hospital hides all other clinics (anus clinic, GLS) and shows only Raghu Hospital doctors', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final clinicRaghu = ClinicModel(
      id: 'clinic-raghu',
      clinicName: 'Raghu Hospital',
      location: '6-2-65, kakaji colony, Hanumakonda',
      city: 'Hanumakonda',
      verified: true,
      verificationStatus: 'APPROVED',
    );
    final clinicAnus = ClinicModel(
      id: 'clinic-anus',
      clinicName: 'anus clinic',
      location: 'Gangastan, Doolapally',
      city: 'Medchal',
      verified: true,
      verificationStatus: 'APPROVED',
    );
    final clinicGls = ClinicModel(
      id: 'clinic-gls',
      clinicName: 'GLS DENTAL LASER & IMPLANT',
      location: 'Kazipet',
      city: 'Hanumakonda',
      verified: true,
      verificationStatus: 'APPROVED',
    );

    final docSri = DoctorModel(
      id: 'doc-sri',
      userId: 'u-sri',
      name: 'Dr. sri',
      specialty: 'Neurology',
      qualification: 'MBBS, MD, DM (Neurology)',
      experienceYears: 9,
      rating: 4.8,
      reviewCount: 12,
      clinicId: 'clinic-raghu',
      clinicName: 'Raghu Hospital',
      phone: '9000011111',
      email: 'sri@gshealth.test',
      licenseNumber: 'LIC-SRI',
      status: 'Available',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '₹500',
    );
    final docRaghu = DoctorModel(
      id: 'doc-raghu',
      userId: 'u-raghu',
      name: 'Dr. Raghu',
      specialty: 'Dermatology',
      qualification: 'MBBS, MD',
      experienceYears: 10,
      rating: 4.7,
      reviewCount: 10,
      clinicId: 'clinic-raghu',
      clinicName: 'Raghu Hospital',
      phone: '9000011112',
      email: 'raghu@gshealth.test',
      licenseNumber: 'LIC-RAGHU',
      status: 'Available',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['11:00 AM'],
      consultationFee: '₹500',
    );

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-raghu',
            'clinicName': 'Raghu Hospital',
            'location': '6-2-65, kakaji colony, Hanumakonda',
            'city': 'Hanumakonda',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-anus',
            'clinicName': 'anus clinic',
            'location': 'Gangastan, Doolapally',
            'city': 'Medchal',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-gls',
            'clinicName': 'GLS DENTAL LASER & IMPLANT',
            'location': 'Kazipet',
            'city': 'Hanumakonda',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
        ];

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      if (clinicId == 'clinic-raghu') {
        return [docSri.toJson(), docRaghu.toJson()];
      }
      return const [];
    };

    service.setClinicsForTesting(
      [clinicRaghu, clinicAnus, clinicGls],
      myFavouriteClinics: [clinicRaghu, clinicAnus, clinicGls],
    );
    service.setDoctorsForTesting([docSri, docRaghu]);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: MyFavouriteClinicsScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final referBtn = find.byKey(const Key('fav_clinic_refer_friend_clinic-raghu'));
    await tester.ensureVisible(referBtn);
    await tester.tap(referBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    // Only Raghu Hospital is shown; anus clinic and GLS DENTAL LASER & IMPLANT are hidden!
    expect(find.text('SELECTED CLINIC'), findsOneWidget);
    expect(find.text('Raghu Hospital'), findsWidgets);
    expect(find.text('anus clinic'), findsNothing);
    expect(find.textContaining('GLS DENTAL'), findsNothing);
    expect(find.byKey(const Key('referral_clinic_result_clinic-anus')), findsNothing);
    expect(find.byKey(const Key('referral_clinic_result_clinic-gls')), findsNothing);
    expect(find.textContaining('Clinics ('), findsNothing);

    // Only Raghu Hospital doctors appear
    expect(find.text('Doctors at Raghu Hospital (2)'), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-sri')), findsOneWidget);
    expect(find.byKey(const Key('referral_doctor_result_doc-raghu')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
