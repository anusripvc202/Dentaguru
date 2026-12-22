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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    lastCreatedPayload = null;

    ApiService.debugFetchClinicsOverride = () async => [
          {
            'id': 'clinic-a',
            'clinicName': 'Alpha Dental Clinic',
            'location': 'Hyderabad',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
          {
            'id': 'clinic-b',
            'clinicName': 'Beta Skin Hospital',
            'location': 'Vizag',
            'verified': true,
            'verificationStatus': 'APPROVED',
          },
        ];

    ApiService.debugFetchClinicDentistsOverride = (
      String clinicId, {
      bool includeUnavailable = true,
    }) async {
      if (clinicId == 'clinic-a') {
        return [
          {
            'id': 'doc-single',
            'userId': 'u-single',
            'name': 'Dr. Single Clinic',
            'specialty': 'Cardiology',
            'clinicId': 'clinic-a',
            'clinicName': 'Alpha Dental Clinic',
            'city': 'Hyderabad',
            'isApproved': true,
            'verificationStatus': 'APPROVED',
            'isAvailable': true,
            'isDeleted': false,
          },
          {
            'id': 'doc-multi',
            'userId': 'u-multi',
            'name': 'Dr. Multi Clinic',
            'specialty': 'Dermatology',
            'clinicId': 'clinic-a',
            'clinicName': 'Alpha Dental Clinic',
            'city': 'Hyderabad',
            'associatedClinics': [
              {'clinicId': 'clinic-a', 'clinicName': 'Alpha Dental Clinic', 'status': 'ACTIVE'},
              {'clinicId': 'clinic-b', 'clinicName': 'Beta Skin Hospital', 'status': 'ACTIVE'},
              {'clinicId': 'clinic-removed', 'clinicName': 'Removed Old Clinic', 'status': 'REMOVED'},
            ],
            'isApproved': true,
            'verificationStatus': 'APPROVED',
            'isAvailable': true,
            'isDeleted': false,
          },
          {
            'id': 'doc-none',
            'userId': 'u-none',
            'name': 'Dr. No Clinic',
            'specialty': 'Orthodontics',
            'clinicId': '',
            'clinicName': '',
            'associatedClinics': const [],
            'isApproved': true,
            'verificationStatus': 'APPROVED',
            'isAvailable': true,
            'isDeleted': false,
          },
        ];
      }
      return [];
    };

    ApiService.debugCreateReferralPayloadOverride = (payload) async {
      lastCreatedPayload = Map<String, dynamic>.from(payload);
      return {
        'success': true,
        'referral': {'id': 'ref-mc-1', ...payload, 'status': 'Pending'},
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

  test('parseAssociatedClinics excludes REMOVED, DELETED, and INACTIVE associations', () {
    final parsed = DoctorModel.parseAssociatedClinics([
      {'clinicId': 'c1', 'clinicName': 'Active Clinic One', 'status': 'ACTIVE'},
      {'clinicId': 'c2', 'clinicName': 'Removed Clinic', 'status': 'REMOVED'},
      {'clinicId': 'c3', 'clinicName': 'Deleted Clinic', 'status': 'DELETED'},
      {'clinicId': 'c4', 'clinicName': 'Inactive Clinic', 'status': 'INACTIVE'},
      {'clinicId': 'c5', 'clinicName': 'Active Clinic Two'},
    ]);
    expect(parsed.map((c) => c['clinicId']).toList(), ['c1', 'c5']);
  });

  testWidgets(
      'Shows single clinic name, multiple clinic names (excluding REMOVED), fallback when empty, and allows selecting clinic for multi-clinic doctor',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await SessionService().saveSession(
      userId: 'clinic-user-a',
      role: 'Clinic',
      name: 'Alpha Dental Clinic',
      email: 'alpha@gshealth.test',
      phone: '9000000099',
      token: 'jwt-alpha',
      metadata: {'clinicId': 'clinic-a'},
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ClinicReferPatientSheet(
            clinicId: 'clinic-a',
            clinicName: 'Alpha Dental Clinic',
            initialDestinationMode: 'doctor',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. Single clinic doctor shows Alpha Dental Clinic
    expect(find.text('Dr. Single Clinic'), findsOneWidget);
    expect(find.textContaining('Alpha Dental Clinic'), findsWidgets);

    // 2. Multi-clinic doctor shows BOTH Alpha & Beta, and NEVER Removed Old Clinic
    expect(find.text('Dr. Multi Clinic'), findsOneWidget);
    expect(
      find.textContaining('Alpha Dental Clinic, Beta Skin Hospital'),
      findsOneWidget,
    );
    expect(find.textContaining('Removed Old Clinic'), findsNothing);

    // 3. Doctor without clinic association shows fallback text
    expect(find.text('Dr. No Clinic'), findsOneWidget);
    expect(find.textContaining('Clinic information not available'),
        findsOneWidget);

    // 4. Select multi-clinic doctor -> multi-clinic dropdown appears
    final multiCard = find.text('Dr. Multi Clinic');
    await tester.ensureVisible(multiCard);
    await tester.tap(multiCard);
    await tester.pumpAndSettle();

    final clinicDropdown =
        find.byKey(const Key('clinic_refer_multi_clinic_dropdown'));
    expect(clinicDropdown, findsOneWidget);

    // Switch chosen clinic to Beta Skin Hospital
    await tester.ensureVisible(clinicDropdown);
    await tester.tap(clinicDropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta Skin Hospital').last);
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const Key('clinic_refer_summary_card')),
        matching: find.text('Beta Skin Hospital'),
      ),
      findsOneWidget,
    );

    // 5. Verify submission payload carries chosen clinic association
    final submitRes = await service.submitPatientReferral(
      referredPatientName: 'Test Patient',
      referredPatientMobile: '9876543210',
      referredPatientAge: '29',
      referredPatientGender: 'Female',
      referredPatientCity: 'Hyderabad',
      referredPatientPincode: '500001',
      referredPatientLocation: 'Banjara Hills',
      requiredSpecialist: 'Dermatology',
      clinicalComplaint: 'Specialist skin consult',
      doctorId: 'doc-multi',
      clinicId: 'clinic-b',
      doctorName: 'Dr. Multi Clinic',
      doctorClinicName: 'Beta Skin Hospital',
    );
    expect(submitRes['success'], isTrue);
    expect(lastCreatedPayload?['doctorId'], 'doc-multi');
    expect(lastCreatedPayload?['clinicId'], 'clinic-b');
  });
}
