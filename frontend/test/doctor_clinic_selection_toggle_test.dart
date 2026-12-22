import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/utils/selection_toggle_helper.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  Map<String, dynamic>? lastCreatedPayload;

  final docSriMap = <String, dynamic>{
    'id': 'doc-sri',
    'userId': 'u-sri',
    'name': 'Dr. sri',
    'specialty': 'Neurology',
    'qualification': 'MBBS, MD, DM (Neurology)',
    'clinicId': 'clinic-raghu',
    'clinicName': 'Raghu Hospital',
    'city': 'Hanumakonda',
    'associatedClinics': [
      {'clinicId': 'clinic-raghu', 'clinicName': 'Raghu Hospital', 'status': 'ACTIVE'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docRaghuMap = <String, dynamic>{
    'id': 'doc-raghu',
    'userId': 'u-raghu',
    'name': 'Dr. Raghu',
    'specialty': 'Dermatology',
    'qualification': 'MBBS, MD',
    'clinicId': 'clinic-raghu',
    'clinicName': 'Raghu Hospital',
    'city': 'Hanumakonda',
    'associatedClinics': [
      {'clinicId': 'clinic-raghu', 'clinicName': 'Raghu Hospital', 'status': 'ACTIVE'},
    ],
    'isApproved': true,
    'verificationStatus': 'APPROVED',
    'isAvailable': true,
    'isDeleted': false,
  };

  final docLokeMap = <String, dynamic>{
    'id': 'doc-loke',
    'userId': 'u-loke',
    'name': 'Dr. Loke',
    'specialty': 'General Dentistry',
    'qualification': 'BDS',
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    lastCreatedPayload = null;

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-devis',
            'clinicName': 'Devis Clinic',
            'location': 'Kompally',
            'city': 'Kompally',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-raghu',
            'clinicName': 'Raghu Hospital',
            'location': 'Hanumakonda',
            'city': 'Hanumakonda',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
        ];

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      if (clinicId == 'clinic-raghu') return [docSriMap, docRaghuMap];
      if (clinicId == 'clinic-devis') return [docLokeMap];
      return [];
    };

    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      lastCreatedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {'id': 'ref-toggle-1', ...payload, 'status': 'Pending'},
      };
    };

    await SessionService().clearSession(notifyBackend: false);
    service = PatientProblemService();
    await service.clearAllData();
    await service.syncClinicsFromApi();
  });

  tearDown(() async {
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicDentistsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    await service.clearAllData();
  });

  test('SelectionToggleHelper toggles single item off on second tap and switches on different ID', () {
    final a = {'id': 'doc-sri', 'name': 'Dr. sri'};
    final b = {'id': 'doc-raghu', 'name': 'Dr. Raghu'};

    final sel1 = SelectionToggleHelper.toggleSingle<Map<String, String>>(current: null, tapped: a, idOf: (m) => m['id']!);
    expect(sel1, a);
    final sel2 = SelectionToggleHelper.toggleSingle<Map<String, String>>(current: sel1, tapped: a, idOf: (m) => m['id']!);
    expect(sel2, isNull);
    final sel3 = SelectionToggleHelper.toggleSingle<Map<String, String>>(current: a, tapped: b, idOf: (m) => m['id']!);
    expect(sel3, b);
  });

  testWidgets('Clinic Dashboard: tap Dr. sri -> selected; tap Dr. sri again -> deselected & summary cleared; submit blocked', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'clinic-user-devis',
      role: 'Clinic',
      name: 'Devis Clinic',
      email: 'devis@gshealth.test',
      phone: '9000000010',
      token: 'jwt-devis',
      metadata: {'clinicId': 'clinic-devis'},
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-devis',
            clinicName: 'Devis Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedClinic: {
              'id': 'clinic-raghu',
              'clinicId': 'clinic-raghu',
              'clinicName': 'Raghu Hospital',
              'city': 'Hanumakonda',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final sriCard = find.byKey(const Key('clinic_refer_dest_item_doctor_doc-sri'));
    final raghuCard = find.byKey(const Key('clinic_refer_dest_item_doctor_doc-raghu'));
    final summaryCard = find.byKey(const Key('clinic_refer_summary_card'));

    // 1. Tap Dr. sri -> selected
    await tester.tap(sriCard);
    await tester.pumpAndSettle();
    expect(find.descendant(of: summaryCard, matching: find.textContaining('Dr. sri')), findsOneWidget);
    expect(find.descendant(of: sriCard, matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);

    // 2. Tap Dr. sri again -> deselected & summary shows Not selected yet
    await tester.tap(sriCard);
    await tester.pumpAndSettle();
    expect(find.descendant(of: summaryCard, matching: find.textContaining('Dr. sri')), findsNothing);
    expect(find.descendant(of: summaryCard, matching: find.text('Not selected yet')), findsNWidgets(2));
    expect(find.descendant(of: sriCard, matching: find.byIcon(Icons.check_circle_rounded)), findsNothing);

    // 3. Tap Dr. sri then Dr. Raghu -> only Dr. Raghu selected
    await tester.tap(sriCard);
    await tester.pumpAndSettle();
    await tester.tap(raghuCard);
    await tester.pumpAndSettle();
    expect(find.descendant(of: sriCard, matching: find.byIcon(Icons.check_circle_rounded)), findsNothing);
    expect(find.descendant(of: raghuCard, matching: find.byIcon(Icons.check_circle_rounded)), findsOneWidget);
    expect(find.descendant(of: summaryCard, matching: find.textContaining('Dr. Raghu')), findsOneWidget);

    // 4. Deselect Dr. Raghu & attempt submit -> blocked, payload null
    await tester.tap(raghuCard);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'No Dest');
    await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '9888812345');
    await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Need consult');
    final submitBtn = find.byKey(const Key('clinic_refer_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    expect(lastCreatedPayload, isNull);
    expect(find.textContaining('Please search and select a destination'), findsOneWidget);
  });

  testWidgets('Clinic Dashboard: locked Favourite Doctor card toggles off on tap and preselected clinic clears via X', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: const ValueKey('fav-doc-deselect'),
            clinicId: 'clinic-devis',
            clinicName: 'Devis Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedDoctor: docSriMap,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('clinic_refer_selected_doctor_only_card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_refer_selected_doctor_tap_deselect')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('clinic_refer_selected_doctor_only_card')), findsNothing);
    expect(find.byKey(const Key('clinic_refer_doctor_clinic_dropdown')), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            key: ValueKey('fav-clinic-clear'),
            clinicId: 'clinic-devis',
            clinicName: 'Devis Clinic',
            initialDestinationMode: 'doctor',
            initialSelectedClinic: {
              'id': 'clinic-raghu',
              'clinicId': 'clinic-raghu',
              'clinicName': 'Raghu Hospital',
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('clinic_refer_selected_clinic_card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_refer_clear_selected_clinic_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('clinic_refer_selected_clinic_card')), findsNothing);
  });

  testWidgets('Doctor Dashboard: doctor card and clinic card toggle off cleanly on second tap', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'doc-self',
      role: 'Dentist',
      name: 'Dr. Self',
      email: 'self@gshealth.test',
      phone: '9000000001',
      token: 'jwt-doc-self',
      metadata: {'dentistId': 'doc-self', 'userId': 'u-self'},
    );
    service.registerDoctor(
      id: 'doc-self',
      userId: 'u-self',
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

    await tester.pumpWidget(
      const MaterialApp(home: DentistTimelineScreen(initialTabIndex: 3)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Select Raghu Hospital from dropdown
    final dropdown = find.byKey(const Key('refer_specialist_clinic_dropdown'));
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Raghu Hospital').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sriCard = find.byKey(const Key('dentist_refer_doctor_doc-sri'));
    final summaryCard = find.byKey(const Key('dentist_refer_summary_card'));
    await tester.ensureVisible(sriCard);
    await tester.tap(sriCard);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.descendant(of: summaryCard, matching: find.textContaining('Dr. sri')), findsOneWidget);

    // Tap Dr. sri again -> deselected!
    await tester.tap(sriCard);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.descendant(of: summaryCard, matching: find.textContaining('Dr. sri')), findsNothing);
  });

  testWidgets('Patient Dashboard: unlocking preselected doctor is NOT re-selected by service notifications', (tester) async {
    tester.view.physicalSize = const Size(1200, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final preDoc = DoctorModel.fromJson(docSriMap);
    await tester.pumpWidget(
      MaterialApp(home: ReferAFriendScreen(preselectedDoctor: preDoc)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('patient_refer_selected_doctor_only_card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('patient_refer_change_doctor_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('patient_refer_selected_doctor_only_card')), findsNothing);

    // Trigger PatientProblemService notification -> must NOT silently re-select preselected doctor!
    service.seedNotificationsForTesting([]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('referral_selected_summary_card')), findsNothing);
    expect(find.byKey(const Key('patient_refer_selected_doctor_only_card')), findsNothing);
  });
}
