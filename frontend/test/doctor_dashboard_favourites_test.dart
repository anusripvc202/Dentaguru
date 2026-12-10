import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_favourite_clinics_screen.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_favourite_doctors_screen.dart';

DoctorModel _doc({
  required String id,
  required String userId,
  required String name,
  String specialty = 'Cardiology',
  String clinicId = 'clinic_1',
  String clinicName = 'Apollo Heart Centre',
  String city = 'Hyderabad',
}) {
  return DoctorModel(
    id: id,
    userId: userId,
    clinicId: clinicId,
    name: name,
    specialty: specialty,
    qualification: 'MD, DM',
    experienceYears: 9,
    rating: 4.8,
    reviewCount: 35,
    clinicName: clinicName,
    clinicAddress: 'Banjara Hills, Hyderabad',
    city: city,
    phone: '+91 8888811111',
    clinicPhone: '8888811111',
    personalPhone: '9999900000',
    canViewPersonalPhone: false,
    email: '',
    status: 'Available',
    verificationStatus: 'VERIFIED',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
    onlineConsultationEnabled: true,
    inPersonConsultationEnabled: true,
  );
}

ClinicModel _clinic({
  required String id,
  required String name,
  String city = 'Hyderabad',
  String address = 'Road No. 12, Banjara Hills, Hyderabad',
  String phone = '+91 8985732912',
  List<String> services = const ['Cardiology', 'General Medicine'],
}) {
  return ClinicModel(
    id: id,
    userId: 'user_$id',
    clinicName: name,
    location: address,
    clinicAddress: address,
    city: city,
    district: city,
    state: 'Telangana',
    pincode: '500034',
    phone: phone,
    services: services,
    verificationStatus: 'VERIFIED',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late DoctorModel docA;
  late DoctorModel docB;
  late DoctorModel docC;
  late ClinicModel clinic1;
  late ClinicModel clinic2;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final service = PatientProblemService();
    await service.clearAllData();

    docA = _doc(id: 'dent_a', userId: 'user_doc_a', name: 'Dr. Alice', clinicId: 'clinic_self', clinicName: 'Alice Clinic');
    docB = _doc(id: 'dent_b', userId: 'user_doc_b', name: 'Dr. Bob', specialty: 'Cardiology', clinicId: 'clinic_1', clinicName: 'Apollo Heart Centre');
    docC = _doc(id: 'dent_c', userId: 'user_doc_c', name: 'Dr. Carol', specialty: 'Neurology', clinicId: 'clinic_2', clinicName: 'Care Medical Clinic', city: 'Bengaluru');

    clinic1 = _clinic(id: 'clinic_1', name: 'Apollo Heart Centre', city: 'Hyderabad');
    clinic2 = _clinic(id: 'clinic_2', name: 'Care Medical Clinic', city: 'Bengaluru', phone: '+91 9849944530');

    service.addTestDoctor(docA);
    service.addTestDoctor(docB);
    service.addTestDoctor(docC);
    service.setClinicsForTesting([clinic1, clinic2]);
    service.currentDoctor = docA;
    service.setDentistMode(true);
  });

  tearDown(() async {
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    ApiService.debugAddDoctorFavouriteDoctorOverride = null;
    ApiService.debugRemoveDoctorFavouriteDoctorOverride = null;
    ApiService.debugFetchDoctorFavouriteClinicsOverride = null;
    ApiService.debugAddDoctorFavouriteClinicOverride = null;
    ApiService.debugRemoveDoctorFavouriteClinicOverride = null;
    await PatientProblemService().clearAllData();
  });

  testWidgets('1. DoctorFavouriteClinicsScreen: Explore, search, add/remove favourite, View Clinic Details, Refer Patient, ZERO Book Appointment', (tester) async {
    final service = PatientProblemService();
    final serverFavIds = <String>[];

    ApiService.debugFetchDoctorFavouriteClinicsOverride = () async => {
          'success': true,
          'clinicIds': List<String>.from(serverFavIds),
        };
    ApiService.debugAddDoctorFavouriteClinicOverride = ({required String clinicId}) async {
      if (!serverFavIds.contains(clinicId)) serverFavIds.insert(0, clinicId);
      return {'success': true, 'clinicIds': List<String>.from(serverFavIds)};
    };
    ApiService.debugRemoveDoctorFavouriteClinicOverride = ({required String clinicId}) async {
      serverFavIds.remove(clinicId);
      return {'success': true, 'clinicIds': List<String>.from(serverFavIds)};
    };

    ClinicModel? referredClinic;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteClinicsScreen(
            onReferPatientToClinic: (c) => referredClinic = c,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initially empty favourite tab with Explore Clinics CTA
    expect(find.text('No Favourite Clinics Yet'), findsOneWidget);
    expect(find.byKey(const Key('doctor_fav_clinics_explore_cta')), findsOneWidget);

    // Switch to Explore Clinics tab
    await tester.tap(find.byKey(const Key('doctor_fav_clinics_explore_cta')));
    await tester.pumpAndSettle();

    expect(find.text('Apollo Heart Centre'), findsOneWidget);
    expect(find.text('Care Medical Clinic'), findsOneWidget);

    // STRICT: NO Book Appointment anywhere
    expect(find.text('Book Appointment'), findsNothing);
    expect(find.text('Book Visit'), findsNothing);

    // Search filters clinics cleanly
    await tester.enterText(find.byKey(const Key('doctor_fav_clinics_search_input')), 'Apollo');
    await tester.pumpAndSettle();
    expect(find.text('Apollo Heart Centre'), findsOneWidget);
    expect(find.text('Care Medical Clinic'), findsNothing);

    // Add Apollo Heart Centre to favourites
    await tester.tap(find.byKey(const Key('doctor_clinic_fav_heart_clinic_1')));
    await tester.pumpAndSettle();
    expect(service.doctorFavouriteClinics.map((c) => c.id), ['clinic_1']);

    // Switch back to Favourite Clinics tab -> Apollo Heart Centre appears
    await tester.enterText(find.byKey(const Key('doctor_fav_clinics_search_input')), '');
    await tester.tap(find.byKey(const Key('doctor_clinics_tab_favourites')));
    await tester.pumpAndSettle();
    expect(find.text('Apollo Heart Centre'), findsOneWidget);
    expect(find.text('Care Medical Clinic'), findsNothing);

    // View Clinic Details opens bottom sheet with clinic info, doctors, Refer Patient to Clinic, and ZERO Book Appointment
    await tester.tap(find.byKey(const Key('doctor_fav_clinic_view_details_clinic_1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('doctor_clinic_details_sheet_clinic_1')), findsOneWidget);
    expect(find.text('Departments & Services'), findsOneWidget);
    expect(find.text('Associated Doctors (1)'), findsOneWidget);
    expect(find.text('Refer Patient to Clinic'), findsOneWidget);
    expect(find.text('Book Appointment'), findsNothing);
    expect(find.text('Book Visit'), findsNothing);

    // Tap Refer Patient from details sheet
    await tester.tap(find.byKey(const Key('doctor_clinic_details_refer_btn_clinic_1')));
    await tester.pumpAndSettle();
    expect(referredClinic?.id, 'clinic_1');

    // Also test card-level Refer Patient button
    referredClinic = null;
    await tester.tap(find.byKey(const Key('doctor_fav_clinic_refer_patient_clinic_1')));
    await tester.pumpAndSettle();
    expect(referredClinic?.id, 'clinic_1');

    // Remove from favourites via heart icon -> returns to clean empty state
    await tester.tap(find.byKey(const Key('doctor_clinic_fav_heart_clinic_1')));
    await tester.pumpAndSettle();
    expect(service.doctorFavouriteClinics, isEmpty);
    expect(find.text('No Favourite Clinics Yet'), findsOneWidget);
  });

  testWidgets('2. DoctorFavouriteDoctorsScreen: Browse tab, add/remove favourite, View Doctor Profile has ZERO Book Appointment', (tester) async {
    final service = PatientProblemService();
    final serverFavDocs = <Map<String, dynamic>>[];

    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {
          'success': true,
          'doctorIds': serverFavDocs.map((d) => d['id']).toList(),
          'doctors': List<Map<String, dynamic>>.from(serverFavDocs),
        };
    ApiService.debugAddDoctorFavouriteDoctorOverride = ({required String targetDoctorId}) async {
      final doc = targetDoctorId == 'dent_b' ? docB : docC;
      serverFavDocs.insert(0, {
        'id': doc.id,
        'userId': doc.userId,
        'name': doc.name,
        'specialty': doc.specialty,
        'qualification': doc.qualification,
        'clinicName': doc.clinicName,
        'city': doc.city,
        'phone': doc.phone,
        'clinicPhone': doc.clinicPhone,
        'verificationStatus': 'VERIFIED',
        'status': 'Available',
      });
      return {
        'success': true,
        'doctorIds': serverFavDocs.map((d) => d['id']).toList(),
        'doctors': List<Map<String, dynamic>>.from(serverFavDocs),
      };
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: DoctorFavouriteDoctorsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Browse Doctors tab (excludes logged-in Dr. Alice!)
    await tester.tap(find.byKey(const Key('doctor_fav_doctors_tab_browse')));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Alice'), findsNothing);
    expect(find.text('Dr. Bob'), findsOneWidget);
    expect(find.text('Dr. Carol'), findsOneWidget);
    expect(find.text('Book Appointment'), findsNothing);

    // Add Dr. Bob to favourites
    await tester.tap(find.byKey(const Key('doctor_favourite_heart_btn_dent_b')));
    await tester.pumpAndSettle();
    expect(service.doctorFavouriteDoctors.map((d) => d.id), ['dent_b']);

    // Switch to Favourite Doctors tab
    await tester.tap(find.byKey(const Key('doctor_fav_doctors_tab_favourites')));
    await tester.pumpAndSettle();
    expect(find.text('Dr. Bob'), findsOneWidget);
    expect(find.text('Book Appointment'), findsNothing);

    // Open View Doctor Profile -> assert ZERO Book Appointment button on profile screen too!
    await tester.tap(find.byKey(const Key('doctor_fav_view_profile_dent_b')));
    await tester.pumpAndSettle();
    expect(find.text('Doctor Profile'), findsOneWidget);
    expect(find.byKey(const Key('book_appointment_button')), findsNothing);
    expect(find.text('Book Appointment'), findsNothing);
    expect(find.byKey(const Key('doctor_profile_refer_patient_btn')), findsOneWidget);
  });

  testWidgets('3. Doctor A vs Doctor B clinic favourite isolation & logout clearing', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteClinicsForTesting(['clinic_1'], ownerDoctorId: 'user_doc_a');
    expect(service.doctorFavouriteClinics.map((c) => c.id), ['clinic_1']);

    // Patient favourite clinics remain completely independent
    expect(service.myFavouriteClinics, isEmpty);

    // Switch to Doctor B -> MUST NOT see Doctor A's favourite clinics!
    service.currentDoctor = docB;
    expect(service.doctorFavouriteClinics, isEmpty);

    // Clear doctor session resets caches cleanly
    await service.clearDoctorSession();
    expect(service.doctorFavouriteClinicIds, isEmpty);
    expect(service.doctorFavouriteDoctors, isEmpty);
  });

  testWidgets('4. Responsive layout check: mobile (360x800) & desktop (1280x800) zero RenderFlex overflow', (tester) async {
    final service = PatientProblemService();
    service.setDoctorFavouriteDoctorsForTesting([docB], ownerDoctorId: 'user_doc_a');
    service.setDoctorFavouriteClinicsForTesting(['clinic_1'], ownerDoctorId: 'user_doc_a');
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {'success': false};
    ApiService.debugFetchDoctorFavouriteClinicsOverride = () async => {'success': false};

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    for (final size in const [Size(360, 800), Size(768, 1024), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      // Test DoctorFavouriteClinicsScreen
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DoctorFavouriteClinicsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Clinic fav screen overflow at $size');
      expect(find.text('Book Appointment'), findsNothing);

      // Test DoctorFavouriteDoctorsScreen
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DoctorFavouriteDoctorsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Doctor fav screen overflow at $size');
      expect(find.text('Book Appointment'), findsNothing);

      // Test DentistTimelineScreen summary cards
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: DentistTimelineScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: 'Doctor dashboard overflow at $size');
      expect(find.byKey(const Key('dentist_open_favourite_doctors_card')), findsOneWidget);
      expect(find.byKey(const Key('dentist_open_favourite_clinics_card')), findsOneWidget);
    }
  });
}
