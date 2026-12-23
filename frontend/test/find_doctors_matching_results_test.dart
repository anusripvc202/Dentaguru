import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late PatientProblemService service;
  late ClinicModel devisClinic;
  late ClinicModel secondClinic;
  late ClinicModel removedClinic;
  late DoctorModel drLoke;
  late DoctorModel drNikhil;
  late DoctorModel drMulti;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SessionService().clearSession();
    service = PatientProblemService();
    await service.clearAllData();

    devisClinic = ClinicModel(
      id: 'clinic-devis',
      userId: 'user-clinic-devis',
      clinicName: 'Devis Clinic',
      location: 'Kompally, Hyd',
      clinicAddress: 'Kompally',
      city: 'Hyd',
      state: 'Telangana',
      pincode: '500100',
      phone: '8985732915',
      verified: true,
      verificationStatus: 'VERIFIED',
      associatedDoctorsCount: 2,
    );

    secondClinic = ClinicModel(
      id: 'clinic-smile',
      userId: 'user-clinic-smile',
      clinicName: 'Smile Care Center',
      location: 'Banjara Hills, Hyderabad',
      clinicAddress: 'Road No 12, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      phone: '9123456780',
      verified: true,
      verificationStatus: 'VERIFIED',
      associatedDoctorsCount: 1,
    );

    removedClinic = ClinicModel(
      id: 'clinic-removed',
      userId: 'user-clinic-removed',
      clinicName: 'Old Removed Clinic',
      location: 'Secunderabad',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500003',
      phone: '9000000001',
      verified: true,
      verificationStatus: 'VERIFIED',
    );

    drLoke = DoctorModel(
      id: 'doc-loke',
      userId: 'user-doc-loke',
      name: 'Dr. Loke',
      specialty: 'General Dentistry',
      qualification: 'BDS, MDS',
      experienceYears: 8,
      rating: 4.8,
      reviewCount: 42,
      clinicId: 'clinic-devis',
      clinicName: 'Devis Clinic',
      clinicAddress: 'Kompally',
      city: 'Hyd',
      state: 'Telangana',
      pincode: '500100',
      phone: '8985732915',
      clinicPhone: '8985732915',
      email: 'loke@example.com',
      status: 'Available',
      onlineStatus: 'Offline',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '500',
      onlineConsultationEnabled: false,
      inPersonConsultationEnabled: true,
    );

    drNikhil = DoctorModel(
      id: 'doc-nikhil',
      userId: 'user-doc-nikhil',
      name: 'Dr. Nikhil',
      specialty: 'Orthodontics',
      qualification: 'MDS',
      experienceYears: 6,
      rating: 4.7,
      reviewCount: 25,
      clinicId: 'clinic-devis',
      clinicName: 'Devis Clinic',
      clinicAddress: 'Kompally',
      city: 'Hyd',
      state: 'Telangana',
      pincode: '500100',
      phone: '8985732915',
      clinicPhone: '8985732915',
      email: 'nikhil@example.com',
      status: 'Available',
      onlineStatus: 'Online',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['11:00 AM'],
      consultationFee: '600',
      onlineConsultationEnabled: true,
      inPersonConsultationEnabled: true,
    );

    drMulti = DoctorModel(
      id: 'doc-multi',
      userId: 'user-doc-multi',
      name: 'Dr. Ananya',
      specialty: 'Cardiology',
      qualification: 'MD, DM',
      experienceYears: 12,
      rating: 4.9,
      reviewCount: 80,
      clinicId: 'clinic-smile',
      clinicName: 'Smile Care Center',
      clinicAddress: 'Road No 12, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      phone: '9123456780',
      clinicPhone: '9123456780',
      email: 'ananya@example.com',
      status: 'Available',
      onlineStatus: 'Online',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['02:00 PM'],
      consultationFee: '800',
      onlineConsultationEnabled: true,
      inPersonConsultationEnabled: true,
      associatedClinics: [
        {
          'clinicId': 'clinic-smile',
          'clinicName': 'Smile Care Center',
          'city': 'Hyderabad',
          'pincode': '500034',
          'status': 'ACTIVE',
        },
        {
          'clinicId': 'clinic-devis',
          'clinicName': 'Devis Clinic',
          'city': 'Hyd',
          'pincode': '500100',
          'status': 'ACTIVE',
        },
        {
          'clinicId': 'clinic-removed',
          'clinicName': 'Old Removed Clinic',
          'city': 'Hyderabad',
          'pincode': '500003',
          'status': 'REMOVED',
        },
      ],
    );

    service.setClinicsForTesting([devisClinic, secondClinic, removedClinic]);
    service.setDoctorsForTesting([drLoke, drNikhil, drMulti]);
  });

  tearDown(() async {
    await service.clearAllData();
    await SessionService().clearSession();
  });

  Future<void> pumpFindDoctors(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: FindDoctorsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  Future<void> enterSearch(WidgetTester tester, String query) async {
    final field = find.byType(TextField).first;
    await tester.ensureVisible(field);
    await tester.enterText(field, query);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('Find Doctors Search Results Enhancement', () {
    testWidgets('1. Searching doctor name "loke" shows Matching Clinics (1) and ONLY Matching Doctors (1) Dr. Loke', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'loke');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. Searching "loke" under Online filter shows Matching Doctors (0) with Show All Matching Doctors button', (tester) async {
      await pumpFindDoctors(tester);
      final onlineBtn = find.textContaining('Online Consulta');
      await tester.ensureVisible(onlineBtn.first);
      await tester.tap(onlineBtn.first);
      await tester.pump(const Duration(milliseconds: 200));

      await enterSearch(tester, 'loke');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.text('Matching Doctors (0)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_matching_doctors_empty')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_show_all_matching_btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('find_doctors_show_all_matching_btn')));
      await tester.tap(find.byKey(const Key('find_doctors_show_all_matching_btn')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. Searching clinic name "Devis Clinic" shows clinic and all 3 active associated doctors without duplicates', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Devis Clinic');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.text('Matching Doctors (3)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Searching clinic contact number "8985732915" shows Devis Clinic and its associated doctors', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, '8985732915');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.text('Matching Doctors (3)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('5. Searching pincode "500100" shows Devis Clinic and its associated doctors', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, '500100');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.text('Matching Doctors (3)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('6. Multi-clinic doctor appears once when searching by doctor name and ignores REMOVED clinic', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Ananya');

      expect(find.text('Matching Clinics (2)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-smile')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-removed')), findsNothing);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('7. Non-matching keyword shows empty state with zero clinics and zero doctors', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'zzzznoresult');

      expect(find.byKey(const Key('find_doctors_matching_clinics_heading')), findsNothing);
      expect(find.byKey(const Key('find_doctors_matching_doctors_heading')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('8. Searching "Dr. Loke" strictly shows ONLY Dr. Loke & Devis Clinic (even with "Dr. Nikhil" and name stored without prefix)', (tester) async {
      final lokeNoPrefix = DoctorModel(
        id: 'doc-loke',
        userId: 'user-doc-loke',
        name: 'Loke',
        specialty: 'General Dentistry',
        qualification: 'BDS, MDS',
        experienceYears: 8,
        rating: 4.8,
        reviewCount: 42,
        clinicId: 'clinic-devis',
        clinicName: 'Devis Clinic',
        clinicAddress: 'Kompally',
        city: 'Hyd',
        state: 'Telangana',
        pincode: '500100',
        phone: '8985732915',
        clinicPhone: '8985732915',
        email: 'loke@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '500',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      service.setDoctorsForTesting([lokeNoPrefix, drNikhil, drMulti]);

      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Dr. Loke');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-smile')), findsNothing);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-removed')), findsNothing);
      // Clinic card itself must show only matching doctor(s), not Dr. Nikhil or Dr. Ananya.
      expect(find.textContaining('Doctors (1):'), findsOneWidget);
      expect(find.textContaining('Dr. Nikhil'), findsNothing);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('9. Searching another doctor "Dr. Nikhil" shows ONLY Dr. Nikhil & Devis Clinic', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Dr. Nikhil');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-smile')), findsNothing);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('10. Clearing search restores full unfiltered doctor list without Matching headings', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Dr. Loke');
      expect(find.text('Matching Doctors (1)'), findsOneWidget);

      await enterSearch(tester, '');
      expect(find.byKey(const Key('find_doctors_matching_clinics_heading')), findsNothing);
      expect(find.byKey(const Key('find_doctors_matching_doctors_heading')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('11. Rapidly changing search keywords leaves zero stale results', (tester) async {
      await pumpFindDoctors(tester);
      final field = find.byType(TextField).first;
      await tester.ensureVisible(field);

      await tester.enterText(field, 'Ananya');
      await tester.pump(const Duration(milliseconds: 80));
      await tester.enterText(field, 'Dr. Loke');
      await tester.pump(const Duration(milliseconds: 80));
      await tester.enterText(field, 'Dr. Nikhil');
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-smile')), findsNothing);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('12. Switching between All Doctors and My Favourite Doctors tabs shows no unrelated results', (tester) async {
      await pumpFindDoctors(tester);
      await enterSearch(tester, 'Dr. Loke');
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);

      final favTab = find.textContaining('My Favourite Doctors');
      await tester.ensureVisible(favTab.first);
      await tester.tap(favTab.first);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('find_doctors_matching_clinics_heading')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);

      final allTab = find.textContaining('All Doctors');
      await tester.ensureVisible(allTab.first);
      await tester.tap(allTab.first);
      await tester.pump(const Duration(milliseconds: 400));

      // All Doctors tab calls _resetAllFilters(), restoring clean unfiltered state without stale headings.
      expect(find.byKey(const Key('find_doctors_matching_clinics_heading')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsOneWidget);

      // Re-searching "Dr. Loke" strictly filters back to ONLY Dr. Loke & Devis Clinic.
      await enterSearch(tester, 'Dr. Loke');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-nikhil')), findsNothing);
      expect(find.byKey(const Key('doctor_card_doc-multi')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('13. Partial text search respects doctor-name intent and never pulls clinics solely by partial clinic name', (tester) async {
      final alphaClinic = ClinicModel(
        id: 'clinic-alpha',
        userId: 'user-clinic-alpha',
        clinicName: 'Alpha Care Clinic',
        location: 'Kompally, Hyderabad',
        clinicAddress: 'Kompally',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500100',
        phone: '7000011111',
        verified: true,
        verificationStatus: 'VERIFIED',
        associatedDoctorsCount: 1,
      );
      final betaClinic = ClinicModel(
        id: 'clinic-beta',
        userId: 'user-clinic-beta',
        clinicName: 'Beta Dental Studio',
        location: 'Madhapur, Hyderabad',
        clinicAddress: 'Madhapur',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500081',
        phone: '7000022222',
        verified: true,
        verificationStatus: 'VERIFIED',
        associatedDoctorsCount: 1,
      );
      final gammaClinic = ClinicModel(
        id: 'clinic-gamma',
        userId: 'user-clinic-gamma',
        clinicName: 'Zqx Care Clinic',
        location: 'Kukatpally, Hyderabad',
        clinicAddress: 'Kukatpally',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500072',
        phone: '7000033333',
        verified: true,
        verificationStatus: 'VERIFIED',
        associatedDoctorsCount: 1,
      );
      final drKiran = DoctorModel(
        id: 'doc-kiran',
        userId: 'user-doc-kiran',
        name: 'Dr. Kiran',
        specialty: 'Dermatology',
        qualification: 'MBBS, MD',
        experienceYears: 9,
        rating: 4.8,
        reviewCount: 30,
        clinicId: 'clinic-alpha',
        clinicName: 'Alpha Care Clinic',
        clinicAddress: 'Kompally',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500100',
        phone: '7000011111',
        clinicPhone: '7000011111',
        email: 'kiran@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '500',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      final drAlpheus = DoctorModel(
        id: 'doc-alp-other',
        userId: 'user-doc-alp-other',
        name: 'Dr. Alpheus',
        specialty: 'General Dentistry',
        qualification: 'BDS',
        experienceYears: 5,
        rating: 4.5,
        reviewCount: 12,
        clinicId: 'clinic-beta',
        clinicName: 'Beta Dental Studio',
        clinicAddress: 'Madhapur',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500081',
        phone: '7000022222',
        clinicPhone: '7000022222',
        email: 'alpheus@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['11:00 AM'],
        consultationFee: '400',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      final drMohan = DoctorModel(
        id: 'doc-mohan',
        userId: 'user-doc-mohan',
        name: 'Dr. Mohan',
        specialty: 'Orthopedics',
        qualification: 'MS',
        experienceYears: 11,
        rating: 4.7,
        reviewCount: 22,
        clinicId: 'clinic-gamma',
        clinicName: 'Zqx Care Clinic',
        clinicAddress: 'Kukatpally',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500072',
        phone: '7000033333',
        clinicPhone: '7000033333',
        email: 'mohan@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['01:00 PM'],
        consultationFee: '600',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      service.setClinicsForTesting([alphaClinic, betaClinic, gammaClinic]);
      service.setDoctorsForTesting([drKiran, drAlpheus, drMohan]);

      await pumpFindDoctors(tester);

      // 1. Searching "alp" MUST match doctor name Dr. Alpheus & Beta Dental Studio ONLY.
      //    Alpha Care Clinic & Dr. Kiran MUST NOT appear just because clinic name contains "alp".
      await enterSearch(tester, 'alp');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-beta')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-alpha')), findsNothing);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.textContaining('Doctors (1): Dr. Alpheus'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-alp-other')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-kiran')), findsNothing);

      // 2. Searching "zqx" when NO doctor name/specialty/location contains "zqx"
      //    falls back to partial clinic name matching -> returns Zqx Care Clinic & Dr. Mohan.
      await enterSearch(tester, 'zqx');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-gamma')), findsOneWidget);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-mohan')), findsOneWidget);

      // 3. Searching "kir" returns ONLY Dr. Kiran & Alpha Care Clinic.
      await enterSearch(tester, 'kir');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-alpha')), findsOneWidget);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-kiran')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-alp-other')), findsNothing);

      // 4. Searching explicit clinic name "Alpha Care Clinic" returns Alpha Care Clinic & Dr. Kiran.
      await enterSearch(tester, 'Alpha Care Clinic');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-alpha')), findsOneWidget);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-kiran')), findsOneWidget);

      // 5. Searching explicit clinic name "Zqx Care Clinic" returns Zqx Care Clinic & Dr. Mohan.
      await enterSearch(tester, 'Zqx Care Clinic');
      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-gamma')), findsOneWidget);
      expect(find.text('Matching Doctors (1)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-mohan')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('14. Partial clinic prefix "gls" finds GLS DENTAL LASER & IMPLANT CENTRE and its doctors', (tester) async {
      final glsClinic = ClinicModel(
        id: 'clinic-gls',
        userId: 'user-clinic-gls',
        clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
        location: 'Kakaji colony , hanumakonda',
        clinicAddress: 'Kakaji colony , hanumakonda',
        city: 'Warangal',
        state: 'Telangana',
        pincode: '506001',
        phone: '9550686566',
        verified: true,
        verificationStatus: 'VERIFIED',
        associatedDoctorsCount: 3,
      );
      final drPradeep = DoctorModel(
        id: 'doc-pradeep',
        userId: 'user-doc-pradeep',
        name: 'Dr. G Pradeep',
        specialty: 'Dentistry',
        qualification: 'BDS, MDS',
        experienceYears: 10,
        rating: 4.9,
        reviewCount: 55,
        clinicId: 'clinic-gls',
        clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
        clinicAddress: 'Kakaji colony , hanumakonda',
        city: 'Warangal',
        state: 'Telangana',
        pincode: '506001',
        phone: '9550686566',
        clinicPhone: '9550686566',
        email: 'pradeep@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '500',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      final drPreetham = DoctorModel(
        id: 'doc-preetham',
        userId: 'user-doc-preetham',
        name: 'Dr. preetham',
        specialty: 'Dentistry',
        qualification: 'BDS',
        experienceYears: 5,
        rating: 4.6,
        reviewCount: 20,
        clinicId: 'clinic-gls',
        clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
        clinicAddress: 'Kakaji colony , hanumakonda',
        city: 'Warangal',
        state: 'Telangana',
        pincode: '506001',
        phone: '9550686566',
        clinicPhone: '9550686566',
        email: 'preetham@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['11:00 AM'],
        consultationFee: '400',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
      );
      final drSana = DoctorModel(
        id: 'doc-sana',
        userId: 'user-doc-sana',
        name: 'Dr. Sana',
        specialty: 'Dentistry',
        qualification: 'BDS',
        experienceYears: 4,
        rating: 4.7,
        reviewCount: 15,
        clinicId: 'clinic-devis',
        clinicName: 'Devis Clinic',
        clinicAddress: 'Kompally',
        city: 'Hyd',
        state: 'Telangana',
        pincode: '500100',
        phone: '8985732915',
        clinicPhone: '8985732915',
        email: 'sana@example.com',
        status: 'Available',
        onlineStatus: 'Online',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['12:00 PM'],
        consultationFee: '400',
        onlineConsultationEnabled: true,
        inPersonConsultationEnabled: true,
        associatedClinics: [
          {
            'clinicId': 'clinic-gls',
            'clinicName': 'GLS DENTAL LASER & IMPLANT CENTRE',
            'city': 'Warangal',
            'pincode': '506001',
            'status': 'ACTIVE',
          },
        ],
      );

      service.setClinicsForTesting([devisClinic, glsClinic]);
      service.setDoctorsForTesting([drLoke, drPradeep, drPreetham, drSana]);

      await pumpFindDoctors(tester);
      await enterSearch(tester, 'gls');

      expect(find.text('Matching Clinics (1)'), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-gls')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_clinic_card_clinic-devis')), findsNothing);
      expect(find.text('Matching Doctors (3)'), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-pradeep')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-preetham')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-sana')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-loke')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
