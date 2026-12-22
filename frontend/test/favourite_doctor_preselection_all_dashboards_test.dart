import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/favourite_doctor_refer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late List<Map<String, dynamic>> favDoctorMaps;

  final docLokeMap = <String, dynamic>{
    'id': 'doc-loke',
    'userId': 'user-loke',
    'name': 'Dr. Loke',
    'specialty': 'General Dentistry',
    'qualification': 'BDS, MDS',
    'clinicId': 'clinic-devis',
    'clinicName': 'Devis Clinic',
    'city': 'Kompally',
    'associatedClinics': [
      {'clinicId': 'clinic-devis', 'clinicName': 'Devis Clinic', 'status': 'ACTIVE'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docPradeepMap = <String, dynamic>{
    'id': 'doc-pradeep',
    'userId': 'user-pradeep',
    'name': 'Dr. G Pradeep',
    'specialty': 'General Dentistry',
    'qualification': 'BDS',
    'clinicId': 'clinic-gls',
    'clinicName': 'GLS Dental Clinic',
    'city': 'Hanumakonda',
    'associatedClinics': [
      {'clinicId': 'clinic-gls', 'clinicName': 'GLS Dental Clinic', 'status': 'ACTIVE'},
      {'clinicId': 'clinic-devis', 'clinicName': 'Devis Clinic', 'status': 'ACTIVE'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docAkhilMap = <String, dynamic>{
    'id': 'doc-akhil',
    'userId': 'user-akhil',
    'name': 'Akhil',
    'specialty': 'Endocrinology',
    'qualification': 'MBBS, MD',
    'clinicId': '',
    'clinicName': '',
    'city': 'Ammirekala',
    'associatedClinics': const [],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docUnavailableMap = <String, dynamic>{
    'id': 'doc-offline',
    'userId': 'user-offline',
    'name': 'Dr. Offline Doc',
    'specialty': 'Cardiology',
    'qualification': 'MD',
    'clinicId': 'clinic-devis',
    'clinicName': 'Devis Clinic',
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': false,
    'availabilityStatus': 'UNAVAILABLE',
    'isDeleted': false,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    favDoctorMaps = [docLokeMap, docPradeepMap, docAkhilMap];

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'location': 'Kompally',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-gls',
            'clinicName': 'GLS Dental Clinic',
            'location': 'Hanumakonda',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
        ];

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      if (clinicId == 'clinic-devis') return [docLokeMap, docPradeepMap];
      if (clinicId == 'clinic-gls') return [docPradeepMap];
      return [];
    };

    ApiService.debugFetchDoctorFavouriteDoctorsOverride = () async => {
          'success': true,
          'doctors': favDoctorMaps,
        };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
    await service.syncClinicsFromApi();
  });

  tearDown(() async {
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDentistsOverride = null;
    ApiService.debugFetchDoctorFavouriteDoctorsOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  group('Doctor Dashboard Favourite Doctor Preselection', () {
    testWidgets(
      'Refer Patient on Dr. Loke shows ONLY Dr. Loke, hides other favourites, and Change Doctor unlocks list',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await SessionService().saveSession(
          userId: 'user-doc-self',
          role: 'Dentist',
          name: 'Dr. Self',
          email: 'self@gshealth.test',
          phone: '9000000001',
          token: 'jwt-doc-self',
          metadata: {'dentistId': 'doc-self', 'userId': 'user-doc-self'},
        );
        service.registerDoctor(
          id: 'doc-self',
          userId: 'user-doc-self',
          name: 'Dr. Self',
          specialty: 'General Dentistry',
          qualification: 'BDS',
          experienceYears: 5,
          clinicId: 'clinic-devis',
          clinicName: 'Devis Clinic',
          phone: '9000000001',
          email: 'self@gshealth.test',
          licenseNumber: 'LIC-SELF',
        );
        await service.syncDoctorFavouriteDoctorsFromApi();

        await tester.pumpWidget(
          const MaterialApp(home: DentistTimelineScreen(initialTabIndex: 0)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        // Open Favourite Doctors screen
        final openFavCard = find.byKey(const Key('dentist_open_favourite_doctors_card'));
        await tester.ensureVisible(openFavCard);
        await tester.tap(openFavCard);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Verify all 3 favourites appear in Favourite Doctors screen
        expect(find.text('Dr. Loke'), findsOneWidget);
        expect(find.text('Dr. G Pradeep'), findsOneWidget);
        expect(find.text('Dr. Akhil'), findsOneWidget);

        // Tap Refer Patient on Dr. Loke's card
        final lokeActions = find.byKey(const Key('doctor_fav_actions_row_doc-loke'));
        await tester.ensureVisible(lokeActions);
        final referBtn = find.descendant(
          of: lokeActions,
          matching: find.text('Refer Patient'),
        );
        await tester.tap(referBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        // Verify ONLY Dr. Loke is shown in the locked Selected Doctor card
        final lockedCard = find.byKey(const Key('dentist_refer_selected_doctor_only_card'));
        expect(lockedCard, findsOneWidget);
        expect(find.descendant(of: lockedCard, matching: find.text('Dr. Loke')), findsOneWidget);
        expect(find.descendant(of: lockedCard, matching: find.textContaining('Devis Clinic')), findsOneWidget);
        expect(find.text('Dr. G Pradeep'), findsNothing);
        expect(find.text('Dr. Akhil'), findsNothing);
        expect(find.byKey(const Key('dentist_refer_favourites_section')), findsNothing);
        expect(find.byKey(const Key('refer_specialist_clinic_dropdown')), findsNothing);

        // Tap Change Doctor -> unlocks selection and shows clinic dropdown
        final changeBtn = find.byKey(const Key('dentist_refer_change_doctor_btn'));
        await tester.ensureVisible(changeBtn);
        await tester.tap(changeBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('dentist_refer_selected_doctor_only_card')), findsNothing);
        expect(find.byKey(const Key('refer_specialist_clinic_dropdown')), findsOneWidget);
      },
    );
  });

  group('Clinic Dashboard Favourite Doctor Preselection', () {
    testWidgets(
      'initialSelectedDoctor shows ONLY Dr. G Pradeep with multi-clinic picker, hides dropdown/search, and Change Doctor unlocks',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await SessionService().saveSession(
          userId: 'clinic-user-devis',
          role: 'Clinic',
          name: 'Devis Clinic',
          email: 'devis@gshealth.test',
          phone: '9000000010',
          token: 'jwt-clinic-devis',
          metadata: {'clinicId': 'clinic-devis'},
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ClinicReferPatientSheet(
                clinicId: 'clinic-devis',
                clinicName: 'Devis Clinic',
                initialDestinationMode: 'doctor',
                initialSelectedDoctor: docPradeepMap,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final lockedCard = find.byKey(const Key('clinic_refer_selected_doctor_only_card'));
        expect(lockedCard, findsOneWidget);
        expect(find.descendant(of: lockedCard, matching: find.text('Dr. G Pradeep')), findsOneWidget);
        expect(find.text('Dr. Loke'), findsNothing);
        expect(find.text('Akhil'), findsNothing);
        expect(find.byKey(const Key('clinic_refer_doctor_clinic_dropdown')), findsNothing);
        expect(find.byKey(const Key('clinic_refer_dest_search_input')), findsNothing);
        expect(find.byKey(const Key('clinic_refer_multi_clinic_dropdown')), findsOneWidget);

        // Tap Change Doctor -> unlocks clinic doctor selector
        final changeBtn = find.byKey(const Key('clinic_refer_change_doctor_btn'));
        await tester.ensureVisible(changeBtn);
        await tester.tap(changeBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('clinic_refer_selected_doctor_only_card')), findsNothing);
        expect(find.byKey(const Key('clinic_refer_doctor_clinic_dropdown')), findsOneWidget);
      },
    );

    testWidgets(
      'unavailable preselected doctor shows error banner and does NOT select another doctor',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ClinicReferPatientSheet(
                clinicId: 'clinic-devis',
                clinicName: 'Devis Clinic',
                initialDestinationMode: 'doctor',
                initialSelectedDoctor: docUnavailableMap,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('clinic_refer_selected_doctor_only_card')), findsOneWidget);
        expect(
          find.textContaining('currently unavailable for referrals'),
          findsOneWidget,
        );
        expect(find.text('Dr. Loke'), findsNothing);
        expect(find.text('Dr. G Pradeep'), findsNothing);
      },
    );
  });

  group('Patient Dashboard Favourite Doctor Preselection', () {
    testWidgets(
      'ReferAFriendScreen with preselectedDoctor Akhil shows ONLY Akhil and clinic fallback, hides other doctors, and Change Doctor unlocks',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final docLoke = DoctorModel.fromJson(docLokeMap);
        final docPradeep = DoctorModel.fromJson(docPradeepMap);
        final docAkhil = DoctorModel.fromJson(docAkhilMap);

        service.registerDoctor(
          id: docLoke.id,
          userId: docLoke.userId,
          name: docLoke.name,
          specialty: docLoke.specialty,
          qualification: docLoke.qualification,
          experienceYears: 6,
          clinicId: docLoke.clinicId,
          clinicName: docLoke.clinicName,
          phone: '9000000101',
          email: 'loke@gshealth.test',
          licenseNumber: 'LIC-LOKE',
        );
        service.registerDoctor(
          id: docPradeep.id,
          userId: docPradeep.userId,
          name: docPradeep.name,
          specialty: docPradeep.specialty,
          qualification: docPradeep.qualification,
          experienceYears: 8,
          clinicId: docPradeep.clinicId,
          clinicName: docPradeep.clinicName,
          phone: '9000000102',
          email: 'pradeep@gshealth.test',
          licenseNumber: 'LIC-PRADEEP',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: ReferAFriendScreen(
              key: const ValueKey('patient-refer-akhil'),
              preselectedDoctor: docAkhil,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        final lockedCard = find.byKey(const Key('patient_refer_selected_doctor_only_card'));
        expect(lockedCard, findsOneWidget);
        expect(find.descendant(of: lockedCard, matching: find.text('Dr. Akhil')), findsOneWidget);
        expect(find.text('Clinic information not available'), findsOneWidget);
        expect(find.text('Dr. Loke'), findsNothing);
        expect(find.text('Dr. G Pradeep'), findsNothing);
        expect(find.byKey(const Key('referral_no_specific_doctor_option')), findsNothing);
        expect(find.byKey(const ValueKey('referral_doctor_search_input')), findsNothing);

        // Tap Change Doctor -> unlocks normal search & doctor selection
        final changeBtn = find.byKey(const Key('patient_refer_change_doctor_btn'));
        await tester.ensureVisible(changeBtn);
        await tester.tap(changeBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('patient_refer_selected_doctor_only_card')), findsNothing);
        expect(find.byKey(const Key('referral_no_specific_doctor_option')), findsOneWidget);
        expect(find.byKey(const ValueKey('referral_doctor_search_input')), findsOneWidget);
      },
    );

    testWidgets(
      'ReferAFriendScreen with unavailable preselectedDoctor shows unavailable banner without selecting another doctor',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final unavailableDoc = DoctorModel.fromJson(docUnavailableMap);
        await tester.pumpWidget(
          MaterialApp(
            home: ReferAFriendScreen(
              key: const ValueKey('patient-refer-unavail'),
              preselectedDoctor: unavailableDoc,
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('patient_refer_unavailable_doctor_banner')), findsOneWidget);
        expect(find.text('Dr. Loke'), findsNothing);
        expect(find.text('Dr. G Pradeep'), findsNothing);
      },
    );

    testWidgets(
      'ReferAFriendScreen without preselectedDoctor preserves normal selection flow',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(
            home: ReferAFriendScreen(key: ValueKey('patient-refer-normal')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byKey(const Key('patient_refer_selected_doctor_only_card')), findsNothing);
        expect(find.byKey(const Key('referral_no_specific_doctor_option')), findsOneWidget);
        expect(find.byKey(const ValueKey('referral_doctor_search_input')), findsOneWidget);
      },
    );

    testWidgets(
      'FavouriteDoctorReferDialog disables submit and shows warning for unavailable doctor',
      (tester) async {
        final unavailableDoc = DoctorModel.fromJson(docUnavailableMap);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FavouriteDoctorReferDialog(favouriteDoctor: unavailableDoc),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('refer_dialog_unavailable_banner')), findsOneWidget);
        final submitBtn = tester.widget<ElevatedButton>(
          find.byKey(const Key('refer_dialog_submit_btn')),
        );
        expect(submitBtn.onPressed, isNull);
      },
    );
  });
}
