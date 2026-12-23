import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/patient/presentation/widgets/referred_patients_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final receivingDoctor = DoctorModel(
    id: 'doc-target-dentist',
    userId: 'doc-target-user',
    name: 'Dr. Target Specialist',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD, DM',
    experienceYears: 14,
    rating: 4.9,
    reviewCount: 42,
    clinicName: 'Metro Heart Centre',
    city: 'Hyderabad',
    phone: '9000000099',
    email: 'target@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹800',
  );

  final sampleApiPayloads = <Map<String, dynamic>>[
    {
      'id': 'ref-doc-1',
      'referralCode': 'REF-DOC-001',
      'referrerPatientId': 'doc-alpha-user',
      'referrerName': 'Dr. Alpha One',
      'referrerPatientName': 'Dr. Alpha One',
      'referrerPhone': '9000000001',
      'referrerPatientPhone': '9000000001',
      'referrerType': 'Doctor',
      'referralSourceType': 'Doctor',
      'referredPatientName': 'Aarav Rao',
      'referredPatientMobile': '9876501111',
      'referredPatientAge': '38',
      'referredPatientGender': 'Male',
      'referredPatientCity': 'Hyderabad',
      'doctorId': 'doc-target-dentist',
      'doctorName': 'Dr. Target Specialist',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Intermittent chest discomfort',
      'status': 'Pending',
      'referralDate': '2026-11-29T10:00:00.000Z',
    },
    {
      'id': 'ref-clinic-1',
      'referralCode': 'REF-CLN-001',
      'referrerPatientId': 'clinic-smile-user',
      'referrerName': 'Smile Care Clinic',
      'referrerPatientName': 'Smile Care Clinic',
      'referrerPhone': '9000000022',
      'referrerPatientPhone': '9000000022',
      'referrerType': 'Clinic',
      'referralSourceType': 'Clinic',
      'referredPatientName': 'Charan Verma',
      'referredPatientMobile': '9876502222',
      'doctorId': 'doc-target-dentist',
      'doctorName': 'Dr. Target Specialist',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Referred from clinic triage desk',
      'status': 'Accepted',
      'referralDate': '2026-11-27T11:15:00.000Z',
    },
    {
      'id': 'ref-pat-1',
      'referralCode': 'REF-PAT-001',
      'referrerPatientId': 'pat-ananya-user',
      'referrerName': 'Ananya Sharma',
      'referrerPatientName': 'Ananya Sharma',
      'referrerPhone': '9876503333',
      'referrerPatientPhone': '9876503333',
      'referrerType': 'Patient',
      'referralSourceType': 'Patient',
      'referredPatientName': 'Esha Kulkarni',
      'referredPatientMobile': '9876504444',
      'doctorId': 'doc-target-dentist',
      'doctorName': 'Dr. Target Specialist',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Friend recommended consultation',
      'status': 'Pending',
      'referralDate': '2026-11-25T16:45:00.000Z',
    },
    {
      'id': 'ref-legacy-1',
      'referralCode': 'REF-LEG-001',
      'referrerPatientId': '',
      'referrerName': 'Not Available',
      'referrerPatientName': 'Not Available',
      'referrerPhone': '',
      'referrerPatientPhone': '',
      'referrerType': 'Other',
      'referralSourceType': 'Other',
      'referredPatientName': 'Farhan Legacy',
      'referredPatientMobile': '9876505555',
      'doctorId': 'doc-target-dentist',
      'doctorName': 'Dr. Target Specialist',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Legacy record without referrer',
      'status': 'Completed',
      'referralDate': '2026-11-20T08:00:00.000Z',
    },
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchDoctorReferralsOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchDoctorReferralsOverride = null;
  });

  group('Doctor Dashboard -> Patient Referrals Complete Referrer Source Details', () {
    test('1. PatientReferral.fromJson normalizes Doctor, Clinic, Patient, and Legacy/Missing referrers cleanly', () {
      final docRef = PatientReferral.fromJson(sampleApiPayloads[0]);
      expect(docRef.displayReferrerName, 'Dr. Alpha One');
      expect(docRef.displayReferrerPhone, '9000000001');
      expect(docRef.normalizedReferrerType, 'Doctor');
      expect(docRef.hasCallableReferrerPhone, isTrue);

      final clinicRef = PatientReferral.fromJson(sampleApiPayloads[1]);
      expect(clinicRef.displayReferrerName, 'Smile Care Clinic');
      expect(clinicRef.displayReferrerPhone, '9000000022');
      expect(clinicRef.normalizedReferrerType, 'Clinic');
      expect(clinicRef.hasCallableReferrerPhone, isTrue);

      final patRef = PatientReferral.fromJson(sampleApiPayloads[2]);
      expect(patRef.displayReferrerName, 'Ananya Sharma');
      expect(patRef.displayReferrerPhone, '9876503333');
      expect(patRef.normalizedReferrerType, 'Patient');

      // Legacy record with empty fields or old 'Patient Referrer' placeholder -> 'Not Available'
      final legacyRef = PatientReferral.fromJson({
        'id': 'ref-old-placeholder',
        'referredPatientName': 'Old Patient',
        'referredPatientMobile': '9876500000',
        'referrerPatientName': 'Patient Referrer',
        'referrerPatientPhone': '',
      });
      expect(legacyRef.displayReferrerName, 'Not Available');
      expect(legacyRef.displayReferrerPhone, 'Not Available');
      expect(legacyRef.normalizedReferrerType, 'Other');
      expect(legacyRef.hasCallableReferrerPhone, isFalse);

      // Direct Supabase fallback shape with nested referrer.role
      final supabaseDoctorRef = PatientReferral.fromJson({
        'id': 'ref-supa-doc',
        'referred_patient_name': 'Supa Patient',
        'referred_patient_mobile': '9876512345',
        'referrer': {
          'id': 'u-doc-1',
          'name': 'Dr. Direct Supa',
          'phone': '9000012345',
          'role': 'DOCTOR',
        },
      });
      expect(supabaseDoctorRef.displayReferrerName, 'Dr. Direct Supa');
      expect(supabaseDoctorRef.displayReferrerPhone, '9000012345');
      expect(supabaseDoctorRef.normalizedReferrerType, 'Doctor');
    });

    testWidgets(
      '2. DentistTimelineScreen Incoming Patient Referrals displays Doctor, Clinic, Patient, and Legacy referrer details + View Details modal',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = PatientProblemService();
        service.setDoctorsForTesting([receivingDoctor]);
        service.currentDoctor = receivingDoctor;

        ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
          return sampleApiPayloads;
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DentistTimelineScreen(initialTabIndex: 2),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        // Ensure section rendered all 4 incoming referrals
        expect(find.byKey(const Key('doctor_requests_incoming_referrals_section')), findsOneWidget);

        // 1) Doctor-to-Doctor referral card assertions
        expect(find.byKey(const Key('doctor_requests_received_referral_card_ref-doc-1')), findsOneWidget);
        expect(find.text('Aarav Rao'), findsOneWidget);
        expect(find.textContaining('Patient Phone: 9876501111'), findsOneWidget);
        expect(find.byKey(const Key('doctor_requests_referrer_name_ref-doc-1')), findsOneWidget);
        expect(find.text('Referred By: Dr. Alpha One'), findsOneWidget);
        expect(find.text('Referrer Phone: 9000000001'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('doctor_requests_referrer_type_ref-doc-1')),
            matching: find.text('Doctor'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('doctor_requests_call_patient_btn_ref-doc-1')), findsOneWidget);
        expect(find.byKey(const Key('doctor_requests_call_referrer_btn_ref-doc-1')), findsOneWidget);

        // Guard: Receiving doctor must NEVER appear as "Referred By"
        expect(find.textContaining('Referred By: Dr. Target Specialist'), findsNothing);

        // 2) Clinic referral card assertions
        expect(find.text('Charan Verma'), findsOneWidget);
        expect(find.text('Referred By: Smile Care Clinic'), findsOneWidget);
        expect(find.text('Referrer Phone: 9000000022'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('doctor_requests_referrer_type_ref-clinic-1')),
            matching: find.text('Clinic'),
          ),
          findsOneWidget,
        );

        // 3) Patient referral card assertions
        expect(find.text('Esha Kulkarni'), findsOneWidget);
        expect(find.text('Referred By: Ananya Sharma'), findsOneWidget);
        expect(find.text('Referrer Phone: 9876503333'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('doctor_requests_referrer_type_ref-pat-1')),
            matching: find.text('Patient'),
          ),
          findsOneWidget,
        );

        // 4) Legacy referral card assertions (Not Available & no referrer call button)
        expect(find.text('Farhan Legacy'), findsOneWidget);
        expect(find.text('Referred By: Not Available'), findsOneWidget);
        expect(find.text('Referrer Phone: Not Available'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('doctor_requests_referrer_type_ref-legacy-1')),
            matching: find.text('Other'),
          ),
          findsOneWidget,
        );
        expect(find.byKey(const Key('doctor_requests_call_referrer_btn_ref-legacy-1')), findsNothing);

        // 5) Open View Details modal for Doctor-to-Doctor referral
        final viewDetailsBtn = find.byKey(const Key('doctor_requests_view_referral_details_btn_ref-doc-1'));
        expect(viewDetailsBtn, findsOneWidget);
        await tester.ensureVisible(viewDetailsBtn);
        await tester.tap(viewDetailsBtn);
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.byKey(const Key('doctor_referral_details_sheet_ref-doc-1')), findsOneWidget);
        expect(find.text('Referral Details'), findsOneWidget);
        expect(find.text('REFERRED BY (REFERRAL SOURCE)'), findsOneWidget);
        expect(find.byKey(const Key('details_call_patient_btn_ref-doc-1')), findsOneWidget);
        expect(find.byKey(const Key('details_call_referrer_btn_ref-doc-1')), findsOneWidget);

        // Clean teardown so periodic sync timers in DentistTimelineScreen are disposed
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      '3. ReferredPatientsSheet displays Referred By & Referrer Phone as info only, and Call button dials ONLY referred patient',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final called = <String>[];
        ReferredPatientsSheet.debugPhoneCallOverride = (phone, label) async {
          called.add('$label:$phone');
          return true;
        };
        addTearDown(() => ReferredPatientsSheet.debugPhoneCallOverride = null);

        final service = PatientProblemService();
        service.setDoctorsForTesting([receivingDoctor]);
        service.currentDoctor = receivingDoctor;

        final missingPhonePayload = Map<String, dynamic>.from(sampleApiPayloads[2])
          ..['id'] = 'ref-pat-missing-phone'
          ..['referredPatientName'] = 'No Phone Patient'
          ..['referredPatientMobile'] = ''
          ..['referred_patient_mobile'] = '';

        ApiService.debugFetchDoctorReferralsOverride = ({String? doctorId}) async {
          return [sampleApiPayloads[0], sampleApiPayloads[1], sampleApiPayloads[2], missingPhonePayload];
        };
        await service.syncDoctorReferralsFromApi(doctorId: receivingDoctor.id);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: ReferredPatientsSheet(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        // 1. Doctor referral: Referrer info visible, referrer Call removed, patient Call dials patient (NOT doctor referrer)
        expect(find.byKey(const Key('referred_sheet_referrer_section_ref-doc-1')), findsOneWidget);
        expect(find.text('Referred By: Dr. Alpha One'), findsOneWidget);
        expect(find.text('Referrer Phone: 9000000001'), findsOneWidget);
        expect(find.byKey(const Key('referred_sheet_call_referrer_ref-doc-1')), findsNothing);
        await tester.tap(find.byKey(const Key('referred_sheet_call_patient_ref-doc-1')));
        await tester.pump();
        expect(called.last, equals('Aarav Rao:9876501111'));

        // 2. Clinic referral: Referrer info visible, referrer Call removed
        expect(find.byKey(const Key('referred_sheet_referrer_section_ref-clinic-1')), findsOneWidget);
        expect(find.text('Referred By: Smile Care Clinic'), findsOneWidget);
        expect(find.text('Referrer Phone: 9000000022'), findsOneWidget);
        expect(find.byKey(const Key('referred_sheet_call_referrer_ref-clinic-1')), findsNothing);

        // 3. Patient referral (Ananya refers Esha): Call dials Esha (NOT Ananya's 9876503333)
        expect(find.byKey(const Key('referred_sheet_call_referrer_ref-pat-1')), findsNothing);
        await tester.ensureVisible(find.byKey(const Key('referred_sheet_call_patient_ref-pat-1')));
        await tester.tap(find.byKey(const Key('referred_sheet_call_patient_ref-pat-1')));
        await tester.pump();
        expect(called.last, equals('Esha Kulkarni:9876504444'));
        expect(called.any((entry) => entry.contains('9876503333') || entry.contains('9000000001')), isFalse);

        // 4. Missing patient phone: shows unavailable label, Call disabled, never dials referrer phone
        final countBefore = called.length;
        expect(find.text('Patient phone not available'), findsOneWidget);
        final missingCallInk = tester.widget<InkWell>(
          find.byKey(const Key('referred_sheet_call_patient_ref-pat-missing-phone')),
        );
        expect(missingCallInk.onTap, isNull);
        expect(called.length, equals(countBefore));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
