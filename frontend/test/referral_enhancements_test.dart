import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/models/medical_specialty_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/refer_patient_flow_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  FlutterSecureStorage.setMockInitialValues({});

  final service = PatientProblemService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugSearchDoctorSpecialistsOverride = null;

    final docSelf = DoctorModel(
      id: 'doc-self-1',
      userId: 'doc-self-u1',
      name: 'Dr. Referrer',
      specialty: 'General Dentistry',
      qualification: 'BDS',
      experienceYears: 7,
      clinicName: 'Smile Hub',
      phone: '+919000000001',
      email: 'refdoc@test.com',
      status: 'Available',
      rating: 4.8,
      reviewCount: 20,
      nextAvailableSlots: const ['10:00 AM'],
      consultationFee: '500',
    );
    final docSpecialist = DoctorModel(
      id: 'doc-spec-2',
      userId: 'doc-spec-u2',
      name: 'Dr. Nephro Specialist',
      specialty: 'Nephrology',
      qualification: 'MBBS, MD, DM',
      experienceYears: 12,
      clinicName: 'Renal Care Hospital',
      phone: '+919000000002',
      email: 'nephro@test.com',
      status: 'Available',
      rating: 4.9,
      reviewCount: 40,
      nextAvailableSlots: const ['11:00 AM'],
      consultationFee: '900',
    );

    service.currentDoctor = docSelf;
    service.setDoctorsForTesting([docSelf, docSpecialist], myDoctors: [docSpecialist]);

    await SessionService().saveSession(
      token: 'test-jwt-doc-1',
      userId: 'doc-self-u1',
      name: 'Dr. Referrer',
      email: 'refdoc@test.com',
      phone: '+919000000001',
      role: 'Dentist',
    );
  });

  tearDown(() {
    ApiService.debugSearchDoctorSpecialistsOverride = null;
  });

  test('MedicalSpecialtyModel canonical list includes expanded medical & dental specialities', () {
    final all = MedicalSpecialtyModel.buildCanonicalDoctorSpecialties();
    expect(all, containsAll(<String>[
      'Cardiology',
      'General Surgery',
      'Hematology',
      'Nephrology',
      'Nutrition & Dietetics',
      'Orthodontics',
      'Plastic & Reconstructive Surgery',
      'Rheumatology',
    ]));
    expect(all.length, greaterThanOrEqualTo(28));
  });

  testWidgets('Doctor Refer a Patient tab provides Add New Patient option and expanded specialities strip', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    ApiService.debugSearchDoctorSpecialistsOverride = ({required String query}) async {
      return {
        'success': true,
        'doctors': [
          {
            'id': 'doc-spec-2',
            'user_id': 'doc-spec-u2',
            'name': 'Dr. Nephro Specialist',
            'specialty': 'Nephrology',
            'qualification': 'MBBS, MD, DM',
            'clinicName': 'Renal Care Hospital',
            'city': 'Hyderabad',
          }
        ],
      };
    };

    await tester.pumpWidget(
      const MaterialApp(
        home: DentistTimelineScreen(initialTabIndex: 3),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    // Verify "Add New Patient" button is visible in Doctor referral tab
    final addNewBtn = find.byKey(const Key('dentist_refer_add_new_patient_button'));
    expect(addNewBtn, findsOneWidget);
    await tester.tap(addNewBtn);
    await tester.pump(const Duration(milliseconds: 250));

    // Enter a brand-new patient not in any patient list
    await tester.enterText(find.byKey(const Key('dentist_refer_patient_name')), 'Walkin Patient Kumar');
    await tester.enterText(find.byKey(const Key('dentist_refer_patient_phone')), '9888877772');
    await tester.pump(const Duration(milliseconds: 200));

    // Verify expanded speciality chips exist and can be selected (e.g., Nephrology)
    final specStrip = find.byKey(const Key('dentist_refer_specialty_strip'));
    expect(specStrip, findsOneWidget);
    final nephroChip = find.byKey(const Key('dentist_refer_specialty_chip_Nephrology'));
    await tester.ensureVisible(nephroChip);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(nephroChip);
    await tester.pump(const Duration(milliseconds: 400));

    // Specialist doctor matching Nephrology appears from search
    expect(find.textContaining('Dr. Nephro Specialist'), findsWidgets);
  });

  testWidgets('Patient ReferAFriendScreen shows expanded medical specialities consistently', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await SessionService().saveSession(
      token: 'test-jwt-pat-1',
      userId: 'pat-1',
      name: 'Patient One',
      email: 'pat1@test.com',
      phone: '+919000000003',
      role: 'Patient',
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: ReferAFriendScreen(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byKey(const Key('referral_specialty_chip_Nephrology')), findsOneWidget);
    expect(find.byKey(const Key('referral_specialty_chip_General Surgery')), findsOneWidget);
    expect(find.byKey(const Key('referral_specialty_chip_Rheumatology')), findsOneWidget);
  });

  testWidgets('ReferPatientFlowDialog in Dentist mode exposes + Add New Patient card', (tester) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReferPatientFlowDialog(isDentistMode: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    final addNewCard = find.byKey(const Key('refer_flow_add_new_patient_card'));
    expect(addNewCard, findsOneWidget);
    await tester.tap(addNewCard);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Enter Patient Details'), findsOneWidget);
  });
}

