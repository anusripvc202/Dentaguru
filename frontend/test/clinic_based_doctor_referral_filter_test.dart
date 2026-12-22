import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late List<String> fetchedClinicIds;
  late Map<String, List<Map<String, dynamic>>> clinicDoctorsDb;
  Map<String, dynamic>? lastCreatedPayload;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    fetchedClinicIds = [];
    lastCreatedPayload = null;

    clinicDoctorsDb = {
      'clinic-x': [
        {
          'id': 'doc-x1',
          'userId': 'user-doc-x1',
          'name': 'Dr. Xavier Cardio',
          'specialty': 'Cardiology',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
        // Duplicate entry of same doctor
        {
          'id': 'doc-x1',
          'userId': 'user-doc-x1',
          'name': 'Dr. Xavier Cardio',
          'specialty': 'Cardiology',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
        // Multi-clinic doctor present in BOTH Clinic X and Clinic Y
        {
          'id': 'doc-multi',
          'userId': 'user-doc-multi',
          'name': 'Dr. Maya MultiClinic',
          'specialty': 'Dermatology',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'associatedClinics': [
            {'clinicId': 'clinic-x', 'clinicName': 'Clinic X Heart'},
            {'clinicId': 'clinic-y', 'clinicName': 'Clinic Y Skin'},
          ],
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
        // Self doctor (Doctor A) — must be excluded on Doctor Dashboard
        {
          'id': 'doc-self',
          'userId': 'user-doc-self',
          'name': 'Dr. Alice Self',
          'specialty': 'General Dentistry',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
        // Unapproved doctor — must be excluded
        {
          'id': 'doc-pending',
          'userId': 'user-doc-pending',
          'name': 'Dr. Pending Unapproved',
          'specialty': 'Orthodontics',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': false,
          'verificationStatus': 'PENDING_VERIFICATION',
          'isAvailable': true,
          'isDeleted': false,
        },
        // Unavailable doctor — must be excluded
        {
          'id': 'doc-unavail',
          'userId': 'user-doc-unavail',
          'name': 'Dr. Offline Unavailable',
          'specialty': 'Orthodontics',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': false,
          'isDeleted': false,
        },
        // Deleted doctor — must be excluded
        {
          'id': 'doc-deleted',
          'userId': 'user-doc-deleted',
          'name': 'Dr. Deleted Removed',
          'specialty': 'Neurology',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': true,
          'accountStatus': 'DELETED',
        },
      ],
      'clinic-y': [
        {
          'id': 'doc-y1',
          'userId': 'user-doc-y1',
          'name': 'Dr. Yash Ortho',
          'specialty': 'Orthodontics',
          'clinicId': 'clinic-y',
          'clinicName': 'Clinic Y Skin',
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
        {
          'id': 'doc-multi',
          'userId': 'user-doc-multi',
          'name': 'Dr. Maya MultiClinic',
          'specialty': 'Dermatology',
          'clinicId': 'clinic-x',
          'clinicName': 'Clinic X Heart',
          'associatedClinics': [
            {'clinicId': 'clinic-x', 'clinicName': 'Clinic X Heart'},
            {'clinicId': 'clinic-y', 'clinicName': 'Clinic Y Skin'},
          ],
          'isApproved': true,
          'verificationStatus': 'APPROVED',
          'isAvailable': true,
          'isDeleted': false,
        },
      ],
      'clinic-empty': [],
    };

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      fetchedClinicIds.add(clinicId);
      return List<dynamic>.from(clinicDoctorsDb[clinicId] ?? const []);
    };

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-x',
            'clinicName': 'Clinic X Heart',
            'location': 'Hyderabad',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-y',
            'clinicName': 'Clinic Y Skin',
            'location': 'Vizag',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-empty',
            'clinicName': 'Clinic Empty Center',
            'location': 'Warangal',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-unapproved',
            'clinicName': 'Clinic Unapproved',
            'location': 'Guntur',
            'verified': false,
            'verificationStatus': 'PENDING_VERIFICATION',
          },
        ];

    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      lastCreatedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {
          'id': 'ref-created-1',
          ...payload,
          'status': 'Pending',
        },
      };
    };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
    await service.syncClinicsFromApi();
  });

  tearDown(() async {
    ApiService.debugFetchClinicDentistsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  testWidgets(
      'ClinicReferPatientSheet defaults to logged-in clinic doctors, filters out ineligible/duplicates, switches cleanly to Clinic Y & handles empty clinic',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'clinic-user-x',
      role: 'Clinic',
      name: 'Clinic X Heart',
      email: 'clinicx@gshealth.test',
      phone: '9000000010',
      token: 'jwt-clinic-x',
      metadata: {'clinicId': 'clinic-x'},
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-x',
            clinicName: 'Clinic X Heart',
            initialDestinationMode: 'doctor',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify backend clinic-scoped endpoint called for logged-in clinic
    expect(fetchedClinicIds, contains('clinic-x'));

    // Only eligible Clinic X doctors appear (no duplicates, no pending/offline/deleted, no Clinic Y-only doctor)
    expect(find.text('Dr. Xavier Cardio'), findsOneWidget);
    expect(find.text('Dr. Maya MultiClinic'), findsOneWidget);
    expect(find.text('Dr. Yash Ortho'), findsNothing);
    expect(find.text('Dr. Pending Unapproved'), findsNothing);
    expect(find.text('Dr. Offline Unavailable'), findsNothing);
    expect(find.text('Dr. Deleted Removed'), findsNothing);

    // Switch dropdown to Clinic Y -> shows only Clinic Y doctors (including multi-clinic Dr. Maya)
    final dropdown = find.byKey(const Key('clinic_refer_doctor_clinic_dropdown'));
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clinic Y Skin').last);
    await tester.pumpAndSettle();

    expect(fetchedClinicIds, contains('clinic-y'));
    expect(find.text('Dr. Yash Ortho'), findsOneWidget);
    expect(find.text('Dr. Maya MultiClinic'), findsOneWidget);
    expect(find.text('Dr. Xavier Cardio'), findsNothing);

    // Switch dropdown to Empty clinic -> shows proper empty state, NO fallback
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clinic Empty Center').last);
    await tester.pumpAndSettle();

    expect(find.text('No doctors available in this clinic.'), findsOneWidget);
    expect(find.text('Dr. Xavier Cardio'), findsNothing);
    expect(find.text('Dr. Yash Ortho'), findsNothing);
  });

  testWidgets(
      'ClinicReferPatientSheet preserves preselected doctor and preselected clinic from favourites callbacks',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'clinic-user-x',
      role: 'Clinic',
      name: 'Clinic X Heart',
      email: 'clinicx@gshealth.test',
      phone: '9000000010',
      token: 'jwt-clinic-x',
      metadata: {'clinicId': 'clinic-x'},
    );

    // Preselected Doctor
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('pre-doc'),
            clinicId: 'clinic-x',
            clinicName: 'Clinic X Heart',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: {
              'id': 'doc-y1',
              'name': 'Dr. Yash Ortho',
              'specialty': 'Orthodontics',
              'clinicId': 'clinic-y',
              'clinicName': 'Clinic Y Skin',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Dr. Yash Ortho (Orthodontics)'), findsOneWidget);

    // Preselected Clinic
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('pre-clinic'),
            clinicId: 'clinic-x',
            clinicName: 'Clinic X Heart',
            initialDestinationMode: 'clinic',
            initialSelectedClinic: {
              'id': 'clinic-y',
              'clinicId': 'clinic-y',
              'clinicName': 'Clinic Y Skin',
              'clinicAddress': 'Vizag',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('clinic_refer_summary_card')),
        matching: find.text('Clinic Y Skin'),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
      'Favourite Clinic -> Refer Patient (doctor mode) loads ONLY selected clinic doctors, excludes ineligible, and supports selecting doctor for referral',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'clinic-user-x',
      role: 'Clinic',
      name: 'Clinic X Heart',
      email: 'clinicx@gshealth.test',
      phone: '9000000010',
      token: 'jwt-clinic-x',
      metadata: {'clinicId': 'clinic-x'},
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('fav-clinic-refer'),
            clinicId: 'clinic-x',
            clinicName: 'Clinic X Heart',
            initialDestinationMode: 'doctor',
            initialSelectedClinic: {
              'id': 'clinic-y',
              'clinicId': 'clinic-y',
              'clinicName': 'Clinic Y Skin',
              'clinicAddress': 'Vizag',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fetchedClinicIds, contains('clinic-y'));
    expect(find.text('Dr. Yash Ortho'), findsOneWidget);
    expect(find.text('Dr. Maya MultiClinic'), findsOneWidget);
    expect(find.text('Dr. Xavier Cardio'), findsNothing);

    // Select doctor from selected clinic and verify summary card updates
    final yashCard = find.text('Dr. Yash Ortho');
    await tester.ensureVisible(yashCard);
    await tester.tap(yashCard);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('clinic_refer_summary_card')),
        matching: find.textContaining('Dr. Yash Ortho'),
      ),
      findsOneWidget,
    );

    // Also verify getDoctorsForClinic(onlyEligible: true) excludes duplicates/ineligible
    service.registerDoctor(
      id: 'doc-x1',
      userId: 'user-doc-x1',
      name: 'Dr. Xavier Cardio',
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 6,
      clinicId: 'clinic-x',
      clinicName: 'Clinic X Heart',
      phone: '9000000011',
      email: 'x1@gshealth.test',
      licenseNumber: 'LIC-X1',
      status: 'Available',
    );
    service.registerDoctor(
      id: 'doc-x-off',
      userId: 'user-doc-x-off',
      name: 'Dr. Offline X',
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 4,
      clinicId: 'clinic-x',
      clinicName: 'Clinic X Heart',
      phone: '9000000012',
      email: 'xoff@gshealth.test',
      licenseNumber: 'LIC-XOFF',
      status: 'Unavailable',
    );
    final eligibleDocs = service.getDoctorsForClinic(
      ClinicModel(id: 'clinic-x', clinicName: 'Clinic X Heart', location: 'Hyd'),
      onlyEligible: true,
    );
    expect(eligibleDocs.any((d) => d.id == 'doc-x1'), isTrue);
    expect(eligibleDocs.any((d) => d.id == 'doc-x-off'), isFalse);
  });

  testWidgets(
      'Doctor Dashboard Refer Patient shows clinic prompt first, filters strictly by selected clinic, excludes self/ineligible/duplicates, and clears stale selection on mode switch',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'user-doc-self',
      role: 'Dentist',
      name: 'Dr. Alice Self',
      email: 'alice@gshealth.test',
      phone: '9000000001',
      token: 'jwt-doc-self',
      metadata: {'dentistId': 'doc-self', 'userId': 'user-doc-self'},
    );
    service.registerDoctor(
      id: 'doc-self',
      userId: 'user-doc-self',
      name: 'Dr. Alice Self',
      specialty: 'General Dentistry',
      qualification: 'BDS',
      experienceYears: 5,
      clinicId: 'clinic-x',
      clinicName: 'Clinic X Heart',
      phone: '9000000001',
      email: 'alice@gshealth.test',
      licenseNumber: 'LIC-SELF',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: DentistTimelineScreen(initialTabIndex: 3),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // No clinic selected -> clear prompt shown, NO doctors displayed by default
    expect(
      find.text(
          'Please select a clinic above to view available specialist doctors.'),
      findsOneWidget,
    );
    expect(find.text('Dr. Xavier Cardio'), findsNothing);
    expect(find.text('Dr. Yash Ortho'), findsNothing);

    // Select Clinic X -> only eligible non-self Clinic X doctors appear
    final dropdown = find.byKey(const Key('refer_specialist_clinic_dropdown'));
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Clinic X Heart').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(fetchedClinicIds, contains('clinic-x'));
    expect(find.text('Dr. Xavier Cardio'), findsOneWidget);
    expect(find.text('Dr. Maya MultiClinic'), findsOneWidget);
    expect(find.text('Dr. Alice Self'), findsNothing);
    expect(find.text('Dr. Yash Ortho'), findsNothing);
    expect(find.text('Dr. Pending Unapproved'), findsNothing);
    expect(find.text('Dr. Offline Unavailable'), findsNothing);
    expect(find.text('Dr. Deleted Removed'), findsNothing);

    // Switch dropdown to Clinic Y -> only Clinic Y doctors appear
    await tester.tap(dropdown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Clinic Y Skin').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Dr. Yash Ortho'), findsOneWidget);
    expect(find.text('Dr. Maya MultiClinic'), findsOneWidget);
    expect(find.text('Dr. Xavier Cardio'), findsNothing);

    // Switch to Clinic mode -> clears doctor list & excludes own clinic (Clinic X) and unapproved clinic
    final clinicPill = find.byKey(const Key('refer_type_clinic_pill'));
    await tester.ensureVisible(clinicPill);
    await tester.tap(clinicPill);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Dr. Yash Ortho'), findsNothing);
    expect(find.text('Clinic X Heart'), findsNothing);
    expect(find.text('Clinic Unapproved'), findsNothing);
    expect(find.text('Clinic Y Skin'), findsOneWidget);

    // Verify referral submission assigns exact destination doctorId & clinicId
    final res = await service.submitPatientReferral(
      referrerPatientId: 'user-doc-self',
      referredPatientName: 'Test Patient',
      referredPatientMobile: '9123456789',
      referredPatientAge: '30',
      referredPatientGender: 'Male',
      referredPatientCity: 'Hyderabad',
      referredPatientPincode: '500001',
      referredPatientLocation: 'Gachibowli',
      requiredSpecialist: 'Orthodontics',
      clinicalComplaint: 'Need ortho consult',
      doctorId: 'doc-y1',
      clinicId: 'clinic-y',
      doctorName: 'Dr. Yash Ortho',
      doctorClinicName: 'Clinic Y Skin',
    );
    expect(res['success'], isTrue);
    expect(lastCreatedPayload?['doctorId'], 'doc-y1');
    expect(lastCreatedPayload?['clinicId'], 'clinic-y');
  });
}
