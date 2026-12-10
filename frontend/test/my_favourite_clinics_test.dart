import 'dart:convert';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final clinic1 = ClinicModel(
    id: 'cli-test-1',
    userId: 'cli-user-1',
    clinicName: 'GS Heart & Care Clinic',
    location: 'Road No. 12, Banjara Hills',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000111222',
    services: const ['Cardiology', 'ECG'],
  );

  final clinic2 = ClinicModel(
    id: 'cli-test-2',
    userId: 'cli-user-2',
    clinicName: 'Smile Craft Dental Centre',
    location: '100 Feet Road, Indiranagar',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    district: 'Bengaluru Urban',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9000333444',
    services: const ['Dental Implants', 'Orthodontics'],
  );

  final clinic3 = ClinicModel(
    id: 'cli-test-3',
    userId: 'cli-user-3',
    clinicName: 'Apollo Wellness Hub',
    location: 'Greams Road',
    clinicAddress: 'Greams Road',
    city: 'Chennai',
    district: 'Chennai District',
    state: 'Tamil Nadu',
    pincode: '600006',
    phone: '9000555666',
  );

  final docAtClinic1 = DoctorModel(
    id: 'doc-cli-101',
    userId: 'doc-u-101',
    clinicId: 'cli-test-1',
    name: 'Dr. Kavitha Narayanan',
    specialty: 'Cardiology',
    qualification: 'MD Cardiology',
    experienceYears: 14,
    rating: 4.9,
    reviewCount: 50,
    clinicName: 'GS Heart & Care Clinic',
    phone: '9888811111',
    email: 'kavitha@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  late Map<String, Set<String>> mockRemoteClinicsDb;
  late Map<String, Set<String>> mockRemoteDoctorsDb;
  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'dentaguru_my_clinic_ids': jsonEncode(['cli-test-1', 'cli-test-2', 'cli-test-3']),
    });

    mockRemoteClinicsDb = {
      'pat-clinics-A': <String>{},
      'pat-clinics-B': <String>{},
    };
    mockRemoteDoctorsDb = {
      'pat-clinics-A': <String>{'doc-cli-101'},
      'pat-clinics-B': <String>{},
    };

    ApiService.debugFetchMyClinicsOverride = ({required String patientId}) async {
      return List<String>.from(mockRemoteClinicsDb[patientId] ?? const <String>[]);
    };
    ApiService.debugAddMyClinicOverride = ({required String patientId, required String clinicId}) async {
      mockRemoteClinicsDb.putIfAbsent(patientId, () => <String>{}).add(clinicId);
      return true;
    };
    ApiService.debugRemoveMyClinicOverride = ({required String patientId, required String clinicId}) async {
      mockRemoteClinicsDb[patientId]?.remove(clinicId);
      return true;
    };
    ApiService.debugFetchMyDoctorsOverride = ({required String patientId}) async {
      return List<String>.from(mockRemoteDoctorsDb[patientId] ?? const <String>[]);
    };

    service = PatientProblemService();
    await service.clearPatientSessionCache();
    service.setDoctorsForTesting([docAtClinic1]);
    service.setClinicsForTesting([clinic1, clinic2, clinic3]);
  });

  tearDown(() async {
    ApiService.debugFetchMyClinicsOverride = null;
    ApiService.debugAddMyClinicOverride = null;
    ApiService.debugRemoveMyClinicOverride = null;
    ApiService.debugFetchMyDoctorsOverride = null;
    await service.clearPatientSessionCache();
  });

  group('My Favourite Clinics — Placement, Details, Add/Remove & Multi-Patient Isolation', () {
    test('1. Patient A & Patient B maintain isolated Favourite Clinics across add, duplicate prevention, remove, refresh, logout/login, without affecting Favourite Doctors', () async {
      // Login Patient A
      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      await service.syncMyFavouriteClinicsFromApi();
      await service.syncMyDoctorsFromApi();
      expect(service.myFavouriteClinics, isEmpty);
      expect(service.myDoctors.map((d) => d.id).toList(), equals(['doc-cli-101']));

      // Patient A adds Clinic 1 (twice to verify no duplicate) and Clinic 2
      await service.addClinicToMyFavourites(clinic1);
      await service.addClinicToMyFavourites(clinic1);
      await service.addClinicToMyFavourites(clinic2);
      expect(service.myFavouriteClinics.map((c) => c.id).toSet(), equals({'cli-test-1', 'cli-test-2'}));
      expect(service.myFavouriteClinics.length, equals(2));

      // Verify legacy global key was purged
      final prefsA = await SharedPreferences.getInstance();
      expect(prefsA.getString('dentaguru_my_clinic_ids'), isNull);
      expect(prefsA.getString('dentaguru_my_clinic_ids_pat-clinics-A'), isNotNull);

      // Logout Patient A -> cleared immediately
      await service.clearPatientSessionCache();
      expect(service.myFavouriteClinics, isEmpty);

      // Login Patient B -> sees empty list (never sees Patient A's clinics!)
      service.updatePatientProfile(
        id: 'pat-clinics-B',
        name: 'Karthik Reddy',
        email: 'karthik@gshealth.test',
        phone: '9888820002',
        age: '35',
        gender: 'Male',
        bloodGroup: 'B+',
        emergencyContact: '9888820002',
        syncRemote: false,
      );
      await service.syncMyFavouriteClinicsFromApi();
      expect(service.myFavouriteClinics, isEmpty);
      expect(service.isClinicFavourite(clinic1.id), isFalse);

      // Patient B adds Clinic 2 & Clinic 3
      await service.addClinicToMyFavourites(clinic2);
      await service.addClinicToMyFavourites(clinic3);
      expect(service.myFavouriteClinics.map((c) => c.id).toSet(), equals({'cli-test-2', 'cli-test-3'}));

      // Switch back to Patient A & refresh -> sees ONLY Clinic 1 & Clinic 2 + Favourite Doctor untouched
      await service.clearPatientSessionCache();
      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      await service.syncMyFavouriteClinicsFromApi();
      await service.syncMyDoctorsFromApi();
      expect(service.myFavouriteClinics.map((c) => c.id).toSet(), equals({'cli-test-1', 'cli-test-2'}));
      expect(service.myDoctors.map((d) => d.id).toList(), equals(['doc-cli-101']));

      // Patient A removes Clinic 2 -> Patient B still keeps Clinic 2 & Clinic 3, and Clinic 2 still exists in allClinics
      await service.removeClinicFromMyFavourites(clinic2);
      expect(service.myFavouriteClinics.map((c) => c.id).toSet(), equals({'cli-test-1'}));
      expect(service.allClinics.any((c) => c.id == clinic2.id), isTrue);

      await service.clearPatientSessionCache();
      service.updatePatientProfile(
        id: 'pat-clinics-B',
        name: 'Karthik Reddy',
        email: 'karthik@gshealth.test',
        phone: '9888820002',
        age: '35',
        gender: 'Male',
        bloodGroup: 'B+',
        emergencyContact: '9888820002',
        syncRemote: false,
      );
      await service.syncMyFavouriteClinicsFromApi();
      expect(service.myFavouriteClinics.map((c) => c.id).toSet(), equals({'cli-test-2', 'cli-test-3'}));
    });

    testWidgets('2. My Favourite Clinics option renders directly below My Favourite Doctors on narrow 360px mobile and navigates to MyFavouriteClinicsScreen', (tester) async {
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      mockRemoteClinicsDb['pat-clinics-A'] = {'cli-test-1'};
      await service.syncMyFavouriteClinicsFromApi();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: PatientDashboardScreen(initialTabIndex: 0),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final favDoctorsTitle = find.text('My Favourite Doctors');
      final favClinicsOption = find.byKey(const Key('home_my_favourite_clinics_option'));

      await tester.scrollUntilVisible(
        favClinicsOption,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      expect(favDoctorsTitle, findsOneWidget);
      expect(favClinicsOption, findsOneWidget);
      expect(find.text('My Favourite Clinics'), findsOneWidget);

      // Verify exact placement: My Favourite Clinics sits below My favourite doctors
      expect(
        tester.getTopLeft(favClinicsOption).dy,
        greaterThan(tester.getBottomLeft(favDoctorsTitle).dy),
      );

      // Tap My Favourite Clinics -> navigates to dedicated MyFavouriteClinicsScreen
      await tester.tap(favClinicsOption);
      await tester.pumpAndSettle();
      expect(find.byType(MyFavouriteClinicsScreen), findsOneWidget);
      expect(find.text('GS Heart & Care Clinic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. MyFavouriteClinicsScreen removes View Details & Remove buttons, shows Book Appointment & Refer Friend, and toggles via Heart icon', (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      mockRemoteClinicsDb['pat-clinics-A'] = {'cli-test-1'};
      await service.syncMyFavouriteClinicsFromApi();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: MyFavouriteClinicsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify clinic card displays required fields + associated doctor
      expect(find.text('GS Heart & Care Clinic'), findsOneWidget);
      expect(find.text('Road No. 12, Banjara Hills'), findsOneWidget);
      expect(find.text('Hyderabad'), findsOneWidget);
      expect(find.text('9000111222'), findsOneWidget);
      expect(find.text('Dr. Kavitha Narayanan'), findsOneWidget);
      expect(find.text('Smile Craft Dental Centre'), findsNothing);

      // Verify View Details and Remove from Favourite buttons are completely removed
      expect(find.text('View Details'), findsNothing);
      expect(find.textContaining('Remove from'), findsNothing);
      expect(find.byKey(const Key('fav_clinic_view_details_cli-test-1')), findsNothing);
      expect(find.byKey(const Key('fav_clinic_remove_cli-test-1')), findsNothing);

      // Verify new Book Appointment & Refer Friend buttons and top-right Heart icon
      expect(find.byKey(const Key('fav_clinic_book_appointment_cli-test-1')), findsOneWidget);
      expect(find.text('Book Appointment'), findsOneWidget);
      expect(find.byKey(const Key('fav_clinic_refer_friend_cli-test-1')), findsOneWidget);
      expect(find.text('Refer Friend'), findsOneWidget);
      expect(find.byKey(const Key('clinic_fav_heart_cli-test-1')), findsOneWidget);

      // Switch to All Clinics tab & Add Smile Craft Dental Centre via heart icon
      await tester.tap(find.byKey(const Key('clinics_tab_all')));
      await tester.pumpAndSettle();
      expect(find.text('Smile Craft Dental Centre'), findsOneWidget);
      expect(find.text('Bengaluru, Bengaluru Urban'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clinic_fav_heart_cli-test-2')));
      await tester.pumpAndSettle();
      expect(service.isClinicFavourite('cli-test-2'), isTrue);

      // Switch back to My Favourites -> both clinics shown, then Remove Clinic 1 via Heart icon
      await tester.tap(find.byKey(const Key('clinics_tab_favourites')));
      await tester.pumpAndSettle();
      expect(find.text('GS Heart & Care Clinic'), findsOneWidget);
      expect(find.text('Smile Craft Dental Centre'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clinic_fav_heart_cli-test-1')));
      await tester.pumpAndSettle();
      expect(find.text('GS Heart & Care Clinic'), findsNothing);
      expect(find.text('Smile Craft Dental Centre'), findsOneWidget);
      expect(service.myFavouriteClinics.length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Book Appointment opens clinic-scoped BookVisitFlowDialog and Refer Friend opens ReferAFriendScreen with preselected clinic', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      mockRemoteClinicsDb['pat-clinics-A'] = {'cli-test-1'};
      await service.syncMyFavouriteClinicsFromApi();

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: MyFavouriteClinicsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Tap Book Appointment -> opens BookVisitFlowDialog scoped to GS Heart & Care Clinic
      await tester.tap(find.byKey(const Key('fav_clinic_book_appointment_cli-test-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(BookVisitFlowDialog), findsOneWidget);
      expect(find.byKey(const Key('book_visit_selected_clinic_banner_cli-test-1')), findsOneWidget);
      // Associated doctor for cli-test-1 is listed inside the booking dialog
      expect(
        find.descendant(
          of: find.byType(BookVisitFlowDialog),
          matching: find.text('Dr. Kavitha Narayanan'),
        ),
        findsOneWidget,
      );

      // Close booking dialog
      Navigator.of(tester.element(find.byType(BookVisitFlowDialog))).pop();
      await tester.pump(const Duration(milliseconds: 300));

      // 2. Tap Refer Friend -> navigates to ReferAFriendScreen with preselectedClinic = cli-test-1
      await tester.tap(find.byKey(const Key('fav_clinic_refer_friend_cli-test-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(ReferAFriendScreen), findsOneWidget);
      final referScreen = tester.widget<ReferAFriendScreen>(find.byType(ReferAFriendScreen));
      expect(referScreen.preselectedClinic?.id, 'cli-test-1');
      expect(referScreen.preselectedClinic?.clinicName, 'GS Heart & Care Clinic');
      expect(tester.takeException(), isNull);
    });

    testWidgets('5. Failed backend removal retains favourite clinic state and shows error message', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      service.updatePatientProfile(
        id: 'pat-clinics-A',
        name: 'Ananya Sharma',
        email: 'ananya@gshealth.test',
        phone: '9888810001',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888810001',
        syncRemote: false,
      );
      mockRemoteClinicsDb['pat-clinics-A'] = {'cli-test-1'};
      await service.syncMyFavouriteClinicsFromApi();

      // Simulate backend failure on remove
      ApiService.debugRemoveMyClinicOverride = ({required String patientId, required String clinicId}) async {
        return false;
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: MyFavouriteClinicsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('clinic_fav_heart_cli-test-1')));
      await tester.pumpAndSettle();

      // Favourite state must be retained and error snackbar shown
      expect(service.isClinicFavourite('cli-test-1'), isTrue);
      expect(find.text('GS Heart & Care Clinic'), findsOneWidget);
      expect(find.textContaining('Unable to remove GS Heart & Care Clinic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
