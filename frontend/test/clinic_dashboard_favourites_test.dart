import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_favourite_clinics_screen.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_favourite_doctors_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  late PatientProblemService service;

  final clinicA = ClinicModel(
    id: 'cln-a',
    userId: 'usr-cln-a',
    clinicName: 'Apex Dental & Care',
    location: 'Banjara Hills, Hyderabad',
    clinicAddress: 'Road No 12, Banjara Hills, Hyderabad',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '+919000011111',
    services: const ['Cardiology', 'General Dentistry'],
  );

  final clinicB = ClinicModel(
    id: 'cln-b',
    userId: 'usr-cln-b',
    clinicName: 'Lotus Heart Hospital',
    location: 'Indiranagar, Bengaluru',
    clinicAddress: '100 Feet Road, Indiranagar, Bengaluru',
    city: 'Bengaluru',
    state: 'Karnataka',
    pincode: '560038',
    phone: '+919000022222',
    services: const ['Cardiology', 'Neurology'],
  );

  final clinicC = ClinicModel(
    id: 'cln-c',
    userId: 'usr-cln-c',
    clinicName: 'Zenith Ortho Centre',
    location: 'Bandra West, Mumbai',
    clinicAddress: 'Linking Road, Bandra West, Mumbai',
    city: 'Mumbai',
    state: 'Maharashtra',
    pincode: '400050',
    phone: '+919000033333',
    services: const ['Orthodontics'],
  );

  final doc1 = DoctorModel(
    id: 'dent-1',
    userId: 'usr-dent-1',
    name: 'Dr. Priya Rao',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD',
    experienceYears: 9,
    rating: 4.9,
    reviewCount: 42,
    clinicId: 'cln-b',
    clinicName: 'Lotus Heart Hospital',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    state: 'Karnataka',
    pincode: '560038',
    phone: '+919111100001',
    clinicPhone: '+919111100001',
    email: 'priya@test.in',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM', '11:30 AM'],
    consultationFee: '₹700',
  );

  final doc2 = DoctorModel(
    id: 'dent-2',
    userId: 'usr-dent-2',
    name: 'Dr. Vikram Sen',
    specialty: 'Orthodontics',
    qualification: 'BDS, MDS',
    experienceYears: 6,
    rating: 4.8,
    reviewCount: 28,
    clinicId: 'cln-c',
    clinicName: 'Zenith Ortho Centre',
    clinicAddress: 'Linking Road, Bandra West',
    city: 'Mumbai',
    state: 'Maharashtra',
    pincode: '400050',
    phone: '+919111100002',
    clinicPhone: '+919111100002',
    email: 'vikram@test.in',
    status: 'Available',
    nextAvailableSlots: const ['02:00 PM', '04:00 PM'],
    consultationFee: '₹600',
  );

  // Simulated persistent backend store per clinic account
  late Map<String, List<String>> backendFavDoctorIdsByClinic;
  late Map<String, List<String>> backendFavClinicIdsByClinic;

  Map<String, dynamic> doctorToApiMap(DoctorModel d) => {
        'id': d.id,
        'user_id': d.userId,
        'name': d.name,
        'specialty': d.specialty,
        'qualification': d.qualification,
        'qualifications': d.qualification,
        'experienceYears': d.experienceYears,
        'clinicId': d.clinicId,
        'clinicName': d.clinicName,
        'clinicAddress': d.clinicAddress,
        'city': d.city,
        'state': d.state,
        'pincode': d.pincode,
        'clinicPhone': d.clinicPhone,
        'availability_status': 'Available',
      };

  Future<void> loginAsClinic(ClinicModel clinic) async {
    await SessionService().saveSession(
      token: 'jwt_${clinic.userId}',
      userId: clinic.userId,
      role: 'Clinic',
      name: clinic.clinicName,
      phone: clinic.phone,
      metadata: {
        'clinicId': clinic.id,
        'clinicName': clinic.clinicName,
      },
    );
    service.setAuthenticatedClinicSession(
      id: clinic.id,
      clinicName: clinic.clinicName,
      location: clinic.location,
      phone: clinic.phone,
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    backendFavDoctorIdsByClinic = {'usr-cln-a': <String>[], 'usr-cln-b': <String>[]};
    backendFavClinicIdsByClinic = {'usr-cln-a': <String>[], 'usr-cln-b': <String>[]};

    service.clearClinicSessionCache();
    service.setClinicsForTesting([clinicA, clinicB, clinicC]);
    service.setDoctorsForTesting([doc1, doc2]);

    ApiService.debugFetchClinicFavouriteDoctorsOverride = () async {
      final uid = SessionService().currentSession?.userId ?? '';
      final ids = List<String>.from(backendFavDoctorIdsByClinic[uid] ?? const []);
      final allDocs = [doc1, doc2];
      final docs = allDocs.where((d) => ids.contains(d.id)).map(doctorToApiMap).toList();
      return {'success': true, 'doctorIds': ids, 'doctors': docs};
    };
    ApiService.debugAddClinicFavouriteDoctorOverride = ({required String targetDoctorId}) async {
      final uid = SessionService().currentSession?.userId ?? '';
      final list = backendFavDoctorIdsByClinic.putIfAbsent(uid, () => <String>[]);
      if (!list.contains(targetDoctorId)) list.insert(0, targetDoctorId);
      final allDocs = [doc1, doc2];
      final docs = allDocs.where((d) => list.contains(d.id)).map(doctorToApiMap).toList();
      return {'success': true, 'doctorIds': List<String>.from(list), 'doctors': docs};
    };
    ApiService.debugRemoveClinicFavouriteDoctorOverride = ({required String targetDoctorId}) async {
      final uid = SessionService().currentSession?.userId ?? '';
      final list = backendFavDoctorIdsByClinic.putIfAbsent(uid, () => <String>[]);
      list.remove(targetDoctorId);
      final allDocs = [doc1, doc2];
      final docs = allDocs.where((d) => list.contains(d.id)).map(doctorToApiMap).toList();
      return {'success': true, 'doctorIds': List<String>.from(list), 'doctors': docs};
    };

    ApiService.debugFetchClinicFavouriteClinicsOverride = () async {
      final uid = SessionService().currentSession?.userId ?? '';
      final ids = List<String>.from(backendFavClinicIdsByClinic[uid] ?? const []);
      return {'success': true, 'clinicIds': ids};
    };
    ApiService.debugAddClinicFavouriteClinicOverride = ({required String clinicId}) async {
      final uid = SessionService().currentSession?.userId ?? '';
      final list = backendFavClinicIdsByClinic.putIfAbsent(uid, () => <String>[]);
      if (!list.contains(clinicId)) list.insert(0, clinicId);
      return {'success': true, 'clinicIds': List<String>.from(list)};
    };
    ApiService.debugRemoveClinicFavouriteClinicOverride = ({required String clinicId}) async {
      final uid = SessionService().currentSession?.userId ?? '';
      final list = backendFavClinicIdsByClinic.putIfAbsent(uid, () => <String>[]);
      list.remove(clinicId);
      return {'success': true, 'clinicIds': List<String>.from(list)};
    };
  });

  tearDown(() async {
    ApiService.debugFetchClinicFavouriteDoctorsOverride = null;
    ApiService.debugAddClinicFavouriteDoctorOverride = null;
    ApiService.debugRemoveClinicFavouriteDoctorOverride = null;
    ApiService.debugFetchClinicFavouriteClinicsOverride = null;
    ApiService.debugAddClinicFavouriteClinicOverride = null;
    ApiService.debugRemoveClinicFavouriteClinicOverride = null;
    service.clearClinicSessionCache();
    await SessionService().clearSession(notifyBackend: false);
  });

  group('Clinic Dashboard — Favourite Doctors & Favourite Clinics', () {
    testWidgets('1. Clinic can add/remove Favourite Doctors via heart icon, prevents duplicates, and opens Doctor Profile', (tester) async {
      await loginAsClinic(clinicA);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ClinicFavouriteDoctorsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Empty state initially
      expect(find.text('No Favourite Doctors Yet'), findsOneWidget);
      expect(find.text('Favourite Doctors (0)'), findsOneWidget);

      // Switch to Browse Doctors tab
      await tester.tap(find.byKey(const Key('clinic_fav_doctors_tab_browse')));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Priya Rao'), findsOneWidget);
      expect(find.text('Dr. Vikram Sen'), findsOneWidget);

      // Tap heart to add Dr. Priya Rao -> updates immediately
      await tester.tap(find.byKey(const Key('clinic_fav_doctor_heart_dent-1')));
      await tester.pumpAndSettle();
      expect(find.text('Favourite Doctors (1)'), findsOneWidget);
      expect(service.isClinicFavouriteDoctor(doc1), isTrue);

      // Switch back to Favourite Doctors tab -> shows Dr. Priya Rao
      await tester.tap(find.byKey(const Key('clinic_fav_doctors_tab_saved')));
      await tester.pumpAndSettle();
      expect(find.text('Dr. Priya Rao'), findsOneWidget);
      expect(find.text('Dr. Vikram Sen'), findsNothing);

      // Tap card / View Profile -> opens DoctorProfileScreen
      await tester.tap(find.byKey(const Key('clinic_fav_view_doctor_dent-1')));
      await tester.pumpAndSettle();
      expect(find.text('Doctor Profile'), findsOneWidget);
      expect(find.text('Dr. Priya Rao'), findsWidgets);

      // Navigate back and remove via heart icon -> returns to empty state immediately
      Navigator.of(tester.element(find.text('Doctor Profile'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('clinic_fav_doctor_heart_dent-1')));
      await tester.pumpAndSettle();
      expect(find.text('Favourite Doctors (0)'), findsOneWidget);
      expect(find.text('No Favourite Doctors Yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. Clinic can add/remove other Clinics via heart icon, excludes own clinic, and opens Clinic Details', (tester) async {
      await loginAsClinic(clinicA);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ClinicFavouriteClinicsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Empty state initially
      expect(find.text('No Favourite Clinics Yet'), findsOneWidget);
      expect(find.text('Explore Clinics (2)'), findsOneWidget); // Excludes own clinicA

      // Switch to Explore Clinics tab
      await tester.tap(find.byKey(const Key('clinic_fav_clinics_tab_explore')));
      await tester.pumpAndSettle();
      expect(find.text('Apex Dental & Care'), findsNothing); // Own clinic excluded
      expect(find.text('Lotus Heart Hospital'), findsOneWidget);
      expect(find.text('Zenith Ortho Centre'), findsOneWidget);

      // Tap heart to add Lotus Heart Hospital
      await tester.tap(find.byKey(const Key('clinic_fav_clinic_heart_cln-b')));
      await tester.pumpAndSettle();
      expect(find.text('Favourite Clinics (1)'), findsOneWidget);
      expect(service.isClinicFavouriteClinic('cln-b'), isTrue);

      // Switch to Favourite Clinics tab and open Clinic Details
      await tester.tap(find.byKey(const Key('clinic_fav_clinics_tab_saved')));
      await tester.pumpAndSettle();
      expect(find.text('Lotus Heart Hospital'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clinic_fav_view_clinic_cln-b')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clinic_fav_details_sheet_cln-b')), findsOneWidget);
      expect(find.text('Departments & Services'), findsOneWidget);

      // Remove via heart icon inside details sheet
      await tester.tap(find.byKey(const Key('clinic_fav_details_heart_cln-b')));
      await tester.pumpAndSettle();
      expect(service.isClinicFavouriteClinic('cln-b'), isFalse);
      expect(tester.takeException(), isNull);
    });

    test('3. Strict multi-clinic isolation & persistence across logout and re-login', () async {
      // Clinic A adds doc1 & clinicB
      await loginAsClinic(clinicA);
      expect(await service.toggleClinicFavouriteDoctor(doc1), isTrue);
      expect(await service.toggleClinicFavouriteClinic(clinicB), isTrue);
      expect(service.clinicFavouriteDoctors.map((d) => d.id), equals(['dent-1']));
      expect(service.clinicFavouriteClinics.map((c) => c.id), equals(['cln-b']));

      // Logout Clinic A -> local cache wiped
      await SessionService().clearSession(notifyBackend: false);
      expect(service.clinicFavouriteDoctors, isEmpty);
      expect(service.clinicFavouriteClinics, isEmpty);

      // Login Clinic B -> sees empty list, NEVER Clinic A's favourites
      await loginAsClinic(clinicB);
      await service.syncClinicFavouriteDoctorsFromApi();
      await service.syncClinicFavouriteClinicsFromApi();
      expect(service.clinicFavouriteDoctors, isEmpty);
      expect(service.clinicFavouriteClinics, isEmpty);

      // Clinic B saves doc2 & clinicC
      expect(await service.toggleClinicFavouriteDoctor(doc2), isTrue);
      expect(await service.toggleClinicFavouriteClinic(clinicC), isTrue);
      expect(service.clinicFavouriteDoctors.map((d) => d.id), equals(['dent-2']));
      expect(service.clinicFavouriteClinics.map((c) => c.id), equals(['cln-c']));

      // Switch back to Clinic A -> restores Clinic A's persisted favourites
      await SessionService().clearSession(notifyBackend: false);
      await loginAsClinic(clinicA);
      await service.syncClinicFavouriteDoctorsFromApi();
      await service.syncClinicFavouriteClinicsFromApi();
      expect(service.clinicFavouriteDoctors.map((d) => d.id), equals(['dent-1']));
      expect(service.clinicFavouriteClinics.map((c) => c.id), equals(['cln-b']));
    });

    testWidgets('4. Clinic Dashboard shows Favourite Doctors & Favourite Clinics summary cards cleanly on mobile (360px) & desktop (1280px)', (tester) async {
      await loginAsClinic(clinicA);
      backendFavDoctorIdsByClinic['usr-cln-a'] = ['dent-1'];
      backendFavClinicIdsByClinic['usr-cln-a'] = ['cln-b'];
      await service.syncClinicFavouriteDoctorsFromApi();
      await service.syncClinicFavouriteClinicsFromApi();

      for (final viewport in const [Size(360, 800), Size(1280, 800)]) {
        tester.view.physicalSize = viewport;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: ClinicDashboardScreen(clinicName: 'Apex Dental & Care'),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(const Key('clinic_open_favourite_doctors_card')), findsOneWidget);
        expect(find.byKey(const Key('clinic_open_favourite_clinics_card')), findsOneWidget);
        expect(find.text('My Favourite Doctors'), findsOneWidget);
        expect(find.text('My Favourite Clinics'), findsOneWidget);
        expect(find.text('1 • Favourite Doctor'), findsOneWidget);
        expect(find.text('1 • Favourite Clinic'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
