import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final raghuClinic = ClinicModel(
    id: 'db80898c-865e-4b3c-adb3-64ef8df23e00',
    userId: '54357410-36b7-4f89-b01c-0fab5117703f',
    clinicName: 'Raghu Hospital',
    location: 'Hanumakonda',
    city: 'Hanumakonda',
    phone: '9849944530',
  );

  final anusClinic = ClinicModel(
    id: '693b6c3d-ee19-402c-a36f-4bf9180e0e26',
    userId: 'usr-anus-clinic',
    clinicName: 'anus clinic',
    location: 'Doolapally',
    city: 'Hyderabad',
    phone: '8976214567',
  );

  final unrelatedClinic = ClinicModel(
    id: 'cli-unrelated-99',
    userId: 'usr-unrelated-99',
    clinicName: 'City Dental Clinic',
    location: 'Madhapur',
    city: 'Hyderabad',
    phone: '9000099999',
  );

  final drRaghu = DoctorModel(
    id: '9462be90-d5ef-4335-9309-a5f85078724b',
    userId: '235e3eed-8db0-42b0-9b10-395b6509ca5e',
    clinicId: raghuClinic.id,
    name: 'Dr. Raghu',
    specialty: 'Dermatology',
    qualification: 'MBBS, MD',
    experienceYears: 25,
    rating: 5.0,
    reviewCount: 0,
    clinicName: 'Raghu Hospital',
    phone: '9849944530',
    email: 'raghu@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  // Dr. sri's primary clinic is "anus clinic", while Raghu Hospital is an associated clinic via clinic_doctors.
  final drSri = DoctorModel(
    id: '742810e7-8d81-4f93-99a7-70c1b77d29c6',
    userId: '7740404b-9c8c-4ca5-af0a-fe0f9ad79f6e',
    clinicId: anusClinic.id,
    name: 'Dr. sri',
    specialty: 'Neurology',
    qualification: 'MBBS, MD, DM (Neurology)',
    experienceYears: 5,
    rating: 5.0,
    reviewCount: 0,
    clinicName: 'anus clinic',
    phone: '8976214567',
    email: 'sri@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹600',
    associatedClinics: [
      {
        'clinicId': anusClinic.id,
        'clinicName': anusClinic.clinicName,
      },
      {
        'clinicId': raghuClinic.id,
        'clinicName': raghuClinic.clinicName,
      },
    ],
  );

  final drUnrelated = DoctorModel(
    id: 'doc-unrelated-99',
    userId: 'usr-doc-unrelated-99',
    clinicId: unrelatedClinic.id,
    name: 'Dr. Other',
    specialty: 'Endodontics',
    qualification: 'MDS',
    experienceYears: 7,
    rating: 4.5,
    reviewCount: 5,
    clinicName: unrelatedClinic.clinicName,
    phone: '9000088888',
    email: 'other@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['04:00 PM'],
    consultationFee: '₹400',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugFetchClinicReferralsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicAppointmentsOverride = null;

    final service = PatientProblemService();
    await service.clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchClinicReferralsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicAppointmentsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  testWidgets(
    'Clinic Dashboard displays recent referrals for multi-clinic doctors (associated via clinic_doctors) matching referral notifications',
    (tester) async {
      tester.view.physicalSize = const Size(412, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      service.setClinicsForTesting([raghuClinic, anusClinic, unrelatedClinic]);
      service.setDoctorsForTesting([drRaghu, drSri, drUnrelated]);
      service.setAuthenticatedClinicSession(
        id: raghuClinic.id,
        clinicName: raghuClinic.clinicName,
        location: raghuClinic.location,
        phone: raghuClinic.phone,
      );
      await SessionService().saveSession(
        role: 'Clinic',
        userId: raghuClinic.userId,
        name: raghuClinic.clinicName,
        phone: raghuClinic.phone,
        email: 'raghuhospital@gshealth.test',
        token: 'clinic-token',
        metadata: {
          'clinicId': raghuClinic.id,
          'clinicName': raghuClinic.clinicName,
        },
      );

      // Simulate unrelated clinic referral in another pool (must NEVER leak)
      service.addTestAdminPatientReferral(
        PatientReferral.fromJson({
          'id': 'ref-unrelated-99',
          'referralCode': 'REF-UNREL-99',
          'referredPatientName': 'Wrong Clinic Patient',
          'referredPatientMobile': '9111122222',
          'doctorId': drUnrelated.id,
          'doctorName': drUnrelated.name,
          'doctorClinicName': unrelatedClinic.clinicName,
          'clinicId': unrelatedClinic.id,
          'status': 'Pending',
          'referralDate': '2026-12-23T13:00:00.000Z',
        }),
      );

      final clinicReferralsPayload = <Map<String, dynamic>>[
        {
          'id': '858806b9-ff18-4745-a799-7134e84ef1fd',
          'referralCode': 'REF-20261223-4D9AB4',
          'referredPatientName': 'ravi',
          'referredPatientMobile': '8976532345',
          'referrerPatientId': '4bdd6e22-d4a3-46e2-939f-836b1ed90884',
          'referrerName': 'Dr. Paul',
          'referrerPhone': '9000000011',
          'referrerType': 'Doctor',
          'doctorId': drSri.id,
          'doctorName': 'Dr. sri',
          'doctorSpecialty': 'Neurology',
          'requiredSpecialist': 'Neurology',
          // Backend populates primary clinic from dentists.clinic_id ("anus clinic")
          'doctorClinicName': 'anus clinic',
          'clinicId': anusClinic.id,
          'clinicalComplaint': 'pain',
          'direction': 'incoming',
          'status': 'Pending',
          'referralDate': '2026-12-23T12:29:08.220Z',
        },
        {
          'id': '1d4c0148-c1e7-4201-961c-43e3f4210174',
          'referralCode': 'REF-20261223-53ABC6',
          'referredPatientName': 'yuki',
          'referredPatientMobile': '3569975423',
          'referrerPatientId': 'a35ac0e4-2f67-43b7-bdb7-df1f18377743',
          'referrerName': 'ramakrishna',
          'referrerPhone': '9000000022',
          'referrerType': 'Patient',
          'doctorId': drSri.id,
          'doctorName': 'Dr. sri',
          'doctorSpecialty': 'Neurology',
          'requiredSpecialist': 'Neurology',
          'doctorClinicName': 'anus clinic',
          'clinicId': anusClinic.id,
          'clinicalComplaint': 'Referral consultation with Dr. sri',
          'direction': 'incoming',
          'status': 'Pending',
          'referralDate': '2026-12-23T12:08:58.649Z',
        },
        {
          'id': '693e6a22-ada0-412e-a561-b3c079deddc2',
          'referralCode': 'REF-20261223-DC3972',
          'referredPatientName': 'anu',
          'referredPatientMobile': '9063663180',
          'referrerPatientId': drSri.userId,
          'referrerName': 'Dr. sri',
          'referrerPhone': '8985732916',
          'referrerType': 'Doctor',
          'doctorId': drRaghu.id,
          'doctorName': 'Dr. Raghu',
          'doctorSpecialty': 'Dermatology',
          'doctorClinicName': 'Raghu Hospital',
          'clinicId': raghuClinic.id,
          'clinicalComplaint': 'Specialist referral consultation requested',
          'direction': 'incoming',
          'status': 'Pending',
          'referralDate': '2026-12-23T09:56:15.519Z',
        },
        {
          'id': '4d7593ba-c6da-4f61-a6cb-eb21a1ee56b1',
          'referralCode': 'REF-20261221-ADE70E',
          'referredPatientName': 'Bindu',
          'referredPatientMobile': '9000000033',
          'referrerPatientId': 'pat-bindu-ref',
          'referrerName': 'Patient Referrer',
          'referrerType': 'Patient',
          'doctorId': drRaghu.id,
          'doctorName': 'Dr. Raghu',
          'doctorSpecialty': 'Dermatology',
          'doctorClinicName': 'Raghu Hospital',
          'clinicId': raghuClinic.id,
          'direction': 'incoming',
          'status': 'Pending',
          'referralDate': '2026-12-21T05:23:13.025Z',
        },
        {
          'id': 'f1bd0db7-5e5e-4405-853e-bd24ac760efe',
          'referralCode': 'REF-20261203-BAF21B',
          'referredPatientName': 'Raju',
          'referredPatientMobile': '9000000044',
          'referrerPatientId': raghuClinic.userId,
          'referrerName': 'Raghu Hospital',
          'referrerType': 'Clinic',
          'referringClinicId': raghuClinic.id,
          'doctorId': 'doc-nikhil',
          'doctorName': 'Dr. Nikhil',
          'doctorClinicName': 'Devis Clinic',
          'direction': 'outgoing',
          'status': 'Pending',
          'referralDate': '2026-12-03T09:01:35.460Z',
        },
      ];

      ApiService.debugFetchClinicReferralsOverride = ({
        String? clinicId,
        String? clinicName,
      }) async =>
          clinicReferralsPayload;

      ApiService.debugFetchNotificationsOverride = ({
        String? role,
        String? userId,
      }) async =>
          [
            {
              'id': 'notif-4d9ab4',
              'recipient_role': 'Clinic',
              'recipient_id': raghuClinic.id,
              'referral_id': '858806b9-ff18-4745-a799-7134e84ef1fd',
              'type': 'clinic_new_referral',
              'title': 'New Patient Referral',
              'message':
                  'Dr. Paul has referred Dr. sri, Neurology for ravi (REF-20261223-4D9AB4) on 2026-12-23. Status: Pending.',
              'read': false,
              'created_at': '2026-12-23T12:29:09.100Z',
            },
          ];

      ApiService.debugFetchAppointmentsOverride = ({
        String? dentistId,
        String? patientId,
      }) async =>
          [];
      ApiService.debugFetchClinicAppointmentsOverride = ({String? clinicId}) async => [];

      // 1. clinicDoctorsFor must include Dr. sri via associatedClinics
      final doctors = service.clinicDoctorsFor(raghuClinic.clinicName);
      expect(doctors.map((d) => d.id), containsAll([drRaghu.id, drSri.id]));
      expect(doctors.map((d) => d.id), isNot(contains(drUnrelated.id)));

      // 2. Pump ClinicDashboardScreen & wait for startup sync
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: ClinicDashboardScreen(clinicName: 'Raghu Hospital', initialTab: 0),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // 3. Overview Patient Referrals card must show all 5 (Incoming 4 · Outgoing 1)
      //    and latest 2 preview cards must be ravi and yuki (Dr. sri's newest referrals).
      expect(find.text('Incoming (4) · Outgoing (1)'), findsOneWidget);
      expect(find.text('Patient: ravi'), findsOneWidget);
      expect(find.text('Patient: yuki'), findsOneWidget);
      expect(find.textContaining('Wrong Clinic Patient'), findsNothing);

      // 4. Opening Notifications & tapping the referral notification opens referrals sheet with ravi & yuki
      await tester.tap(find.byKey(const Key('clinic_notifications_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('New Patient Referral'), findsOneWidget);
      await tester.tap(find.text('New Patient Referral'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const Key('clinic_referrals_full_sheet')), findsOneWidget);
      expect(find.text('ravi'), findsOneWidget);
      expect(find.text('yuki'), findsOneWidget);
      expect(find.text('Wrong Clinic Patient'), findsNothing);
    },
  );
}
