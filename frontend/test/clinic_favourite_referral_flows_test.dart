import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  Map<String, dynamic>? lastCreatedPayload;
  late List<String> fetchedClinicIds;

  final docLoke = <String, dynamic>{
    'id': 'doc-loke',
    'userId': 'u-loke',
    'name': 'Dr. Loke',
    'specialty': 'General Dentistry',
    'qualification': 'BDS, MDS',
    'clinicId': 'clinic-devis',
    'clinicName': 'Devis Clinic',
    'city': 'Kompally',
    'clinicAddress': 'Kompally Main Road',
    'associatedClinics': [
      {'clinicId': 'clinic-devis', 'clinicName': 'Devis Clinic', 'status': 'ACTIVE'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docPradeep = <String, dynamic>{
    'id': 'doc-pradeep',
    'userId': 'u-pradeep',
    'name': 'Dr. G Pradeep',
    'specialty': 'General Dentistry',
    'qualification': 'BDS',
    'clinicId': 'clinic-devis',
    'clinicName': 'Devis Clinic',
    'city': 'Kompally',
    'associatedClinics': [
      {'clinicId': 'clinic-devis', 'clinicName': 'Devis Clinic', 'status': 'ACTIVE'},
      {'clinicId': 'clinic-gls', 'clinicName': 'GLS Dental Clinic', 'status': 'ACTIVE'},
      {'clinicId': 'clinic-old', 'clinicName': 'Removed Old Clinic', 'status': 'REMOVED'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docOtherClinic = <String, dynamic>{
    'id': 'doc-gls-only',
    'userId': 'u-gls-only',
    'name': 'Dr. GLS Only',
    'specialty': 'Orthodontics',
    'clinicId': 'clinic-gls',
    'clinicName': 'GLS Dental Clinic',
    'city': 'Hanumakonda',
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docNoClinic = <String, dynamic>{
    'id': 'doc-no-clinic',
    'userId': 'u-no-clinic',
    'name': 'Dr. No Clinic Assoc',
    'specialty': 'Endocrinology',
    'qualification': 'MBBS, MD',
    'clinicId': '',
    'clinicName': '',
    'associatedClinics': const [],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    lastCreatedPayload = null;
    fetchedClinicIds = [];

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-own',
            'clinicName': 'Own Referring Clinic',
            'location': 'Secunderabad',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'location': 'Kompally',
            'city': 'Kompally',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-gls',
            'clinicName': 'GLS Dental Clinic',
            'location': 'Hanumakonda',
            'city': 'Hanumakonda',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-empty',
            'clinicName': 'Empty Clinic',
            'location': 'Warangal',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
        ];

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      fetchedClinicIds.add(clinicId);
      if (clinicId == 'clinic-devis') {
        return [
          docLoke,
          docLoke, // duplicate should be deduped
          docPradeep,
          {
            'id': 'doc-unapproved',
            'userId': 'u-unapproved',
            'name': 'Dr. Unapproved',
            'specialty': 'Dermatology',
            'clinicId': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'isApproved': false,
            'verificationStatus': 'PENDING_VERIFICATION',
            'isAvailable': true,
            'isDeleted': false,
          },
          {
            'id': 'doc-offline',
            'userId': 'u-offline',
            'name': 'Dr. Offline',
            'specialty': 'Neurology',
            'clinicId': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'isApproved': true,
            'verificationStatus': 'APPROVED',
            'isAvailable': false,
            'isDeleted': false,
          },
        ];
      }
      if (clinicId == 'clinic-gls') return [docOtherClinic, docPradeep];
      return [];
    };

    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      lastCreatedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {'id': 'ref-test-1', ...payload, 'status': 'Pending'},
      };
    };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
    await service.syncClinicsFromApi();

    await SessionService().saveSession(
      userId: 'clinic-user-own',
      role: 'Clinic',
      name: 'Own Referring Clinic',
      email: 'own@gshealth.test',
      phone: '9000000010',
      token: 'jwt-own-clinic',
      metadata: {'clinicId': 'clinic-own'},
    );
  });

  tearDown(() async {
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDentistsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  testWidgets('Test A — Favourite Doctor preselects ONLY Dr. Loke, shows Devis Clinic, and submits exact doctorId & clinicId', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: docLoke,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const Key('clinic_refer_selected_doctor_only_card'));
    expect(card, findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Dr. Loke')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.text('Clinic: Devis Clinic')), findsOneWidget);
    expect(find.text('Dr. G Pradeep'), findsNothing);
    expect(find.text('Dr. GLS Only'), findsNothing);

    // Switch to New Patient and submit
    await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'Ravi Test');
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '9888877777');
    await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Dental evaluation');
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(lastCreatedPayload, isNotNull);
    expect(lastCreatedPayload!['doctorId'], 'doc-loke');
    expect(lastCreatedPayload!['clinicId'], 'clinic-devis');
    expect(lastCreatedPayload!['doctorClinicName'], 'Devis Clinic');
  });

  testWidgets('Test B — Favourite Clinic displays Selected Clinic card, loads ONLY Devis Clinic eligible doctors, dedupes, and submits exact IDs', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedClinic: {
              'id': 'clinic-devis',
              'clinicId': 'clinic-devis',
              'clinicName': 'Devis Clinic',
              'clinicAddress': 'Kompally',
              'city': 'Kompally',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fetchedClinicIds, contains('clinic-devis'));
    final clinicCard = find.byKey(const Key('clinic_refer_selected_clinic_card'));
    expect(clinicCard, findsOneWidget);
    expect(find.descendant(of: clinicCard, matching: find.text('Devis Clinic')), findsOneWidget);
    expect(find.text('Dr. Loke'), findsOneWidget);
    expect(find.text('Dr. G Pradeep'), findsOneWidget);
    expect(find.text('Dr. GLS Only'), findsNothing);
    expect(find.text('Dr. Unapproved'), findsNothing);
    expect(find.text('Dr. Offline'), findsNothing);

    await tester.tap(find.text('Dr. Loke'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'Sita Test');
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '9888866666');
    await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Checkup');
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(lastCreatedPayload, isNotNull);
    expect(lastCreatedPayload!['clinicId'], 'clinic-devis');
    expect(lastCreatedPayload!['doctorId'], 'doc-loke');
  });

  testWidgets('Test C — Multi-clinic doctor excludes REMOVED clinic and submits selected second clinic association', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: docPradeep,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Clinic: Devis Clinic'), findsOneWidget);
    expect(find.text('Clinic: GLS Dental Clinic'), findsOneWidget);
    expect(find.textContaining('Removed Old Clinic'), findsNothing);

    final clinicDropdown = find.byKey(const Key('clinic_refer_multi_clinic_dropdown'));
    await tester.ensureVisible(clinicDropdown);
    await tester.tap(clinicDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('GLS Dental Clinic').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'Kiran Test');
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '9888855555');
    await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Multi clinic consult');
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(lastCreatedPayload, isNotNull);
    expect(lastCreatedPayload!['doctorId'], 'doc-pradeep');
    expect(lastCreatedPayload!['clinicId'], 'clinic-gls');
    expect(lastCreatedPayload!['doctorClinicName'], 'GLS Dental Clinic');
  });

  testWidgets('Test D — Doctor without clinic shows fallback (NOT own clinic), empty clinic shows exact message, unavailable doctor blocks submit', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. Doctor without clinic association must NOT attribute Own Referring Clinic
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: const ValueKey('no-clinic-doc'),
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: docNoClinic,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Clinic information not available'), findsWidgets);
    expect(find.text('Clinic: Own Referring Clinic'), findsNothing);

    // 2. Empty clinic shows exact empty state
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('empty-clinic'),
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedClinic: {
              'id': 'clinic-empty',
              'clinicId': 'clinic-empty',
              'clinicName': 'Empty Clinic',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No doctors available in this clinic.'), findsOneWidget);
    expect(find.text('Dr. Loke'), findsNothing);

    // 3. Unavailable doctor blocks submit
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('unavail-doc'),
            clinicId: 'clinic-own',
            clinicName: 'Own Referring Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: {
              'id': 'doc-off',
              'name': 'Dr. Offline',
              'specialty': 'Cardiology',
              'isApproved': true,
              'isAvailable': false,
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'Block Test');
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '9888844444');
    await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Blocked');
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    expect(lastCreatedPayload, isNull);
    expect(find.textContaining('currently unavailable for referrals'), findsWidgets);
  });
}
