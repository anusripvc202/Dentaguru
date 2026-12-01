import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final clinic1 = ClinicModel(
    id: 'cli-ref-1',
    userId: 'cli-u-1',
    clinicName: 'GS Heart & Care Clinic',
    location: 'Road No. 12, Banjara Hills',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    district: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9000111222',
    services: const ['Cardiology'],
  );

  final clinic2 = ClinicModel(
    id: 'cli-ref-2',
    userId: 'cli-u-2',
    clinicName: 'Smile Craft Dental Centre',
    location: '100 Feet Road, Indiranagar',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    district: 'Bengaluru Urban',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9000333444',
    services: const ['Orthodontics'],
  );

  final doc1 = DoctorModel(
    id: 'doc-ref-1',
    userId: 'doc-u-1',
    clinicId: 'cli-ref-1',
    name: 'Dr. Kavitha Narayanan',
    specialty: 'Cardiology',
    qualification: 'MD Cardiology',
    experienceYears: 14,
    rating: 4.9,
    reviewCount: 40,
    clinicName: 'GS Heart & Care Clinic',
    clinicAddress: 'Road No. 12, Banjara Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '9888811111',
    email: 'kavitha@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹600',
  );

  final doc2 = DoctorModel(
    id: 'doc-ref-2',
    userId: 'doc-u-2',
    clinicId: 'cli-ref-2',
    name: 'Dr. Vikram Sen',
    specialty: 'Orthodontics',
    qualification: 'MDS Orthodontics',
    experienceYears: 9,
    rating: 4.7,
    reviewCount: 22,
    clinicName: 'Smile Craft Dental Centre',
    clinicAddress: '100 Feet Road, Indiranagar',
    city: 'Bengaluru',
    state: 'Karnataka',
    pincode: '560038',
    phone: '9888822222',
    email: 'vikram@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹500',
  );

  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugSearchReferralTargetsOverride = ({
      required String query,
      String specialty = '',
    }) async {
      return {'success': true, 'doctors': const [], 'clinics': const []};
    };
    ApiService.debugCreateReferralPayloadOverride = null;

    service = PatientProblemService();
    service.currentPatient = PatientProfile(
      id: 'pat-ref-ui-1',
      name: 'Ananya Sharma',
      email: 'ananya@gshealth.test',
      phone: '9888899999',
    );
    service.setDoctorsForTesting([doc1, doc2]);
    service.setClinicsForTesting([clinic1, clinic2]);
  });

  tearDown(() {
    ApiService.debugSearchReferralTargetsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  group('Refer a Friend — Unified Search & Doctor/Clinic Referral Submission', () {
    testWidgets('1. Displays exact search placeholder and filters Doctors & Clinics by doctor name, speciality, clinic name, pincode, and address with clear badges & no-results/error states', (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ReferAFriendScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Verify exact search placeholder text
      final searchFieldFinder = find.byKey(const ValueKey('referral_doctor_search_input'));
      expect(searchFieldFinder, findsOneWidget);
      expect(
        find.text('Search doctor by name, speciality, clinic by pincode and address'),
        findsOneWidget,
      );

      // Verify DOCTOR & CLINIC distinction badges are rendered
      expect(find.text('DOCTOR'), findsWidgets);
      expect(find.text('CLINIC'), findsWidgets);

      // Search 1: By Doctor Name
      await tester.enterText(searchFieldFinder, 'Kavitha');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_doctor_result_doc-ref-1')), findsOneWidget);
      expect(find.byKey(const Key('referral_doctor_result_doc-ref-2')), findsNothing);

      // Search 2: By Doctor Speciality
      await tester.enterText(searchFieldFinder, 'Orthodontics');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_doctor_result_doc-ref-2')), findsOneWidget);
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-2')), findsOneWidget);

      // Search 3: By Clinic Name
      await tester.enterText(searchFieldFinder, 'Smile Craft');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-2')), findsOneWidget);
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-1')), findsNothing);

      // Search 4: By Clinic Pincode
      await tester.enterText(searchFieldFinder, '560038');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-2')), findsOneWidget);
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-1')), findsNothing);

      // Search 5: By Clinic Address
      await tester.enterText(searchFieldFinder, 'Banjara Hills');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-1')), findsOneWidget);
      expect(find.byKey(const Key('referral_doctor_result_doc-ref-1')), findsOneWidget);
      expect(find.byKey(const Key('referral_clinic_result_cli-ref-2')), findsNothing);

      // No-results state
      await tester.enterText(searchFieldFinder, 'NonExistentClinicXYZ999');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_search_no_results')), findsOneWidget);

      // Error state with Retry button when backend search returns failure
      ApiService.debugSearchReferralTargetsOverride = ({
        required String query,
        String specialty = '',
      }) async {
        return {'success': false, 'message': 'Search service temporarily unavailable'};
      };
      await tester.enterText(searchFieldFinder, 'AnotherMissingQuery');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_search_error')), findsOneWidget);
      expect(find.byKey(const Key('referral_search_retry_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. Selecting a Clinic auto-populates Selected Clinic card and submits clinic referral with clinicId (without re-selecting)', (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? submittedPayload;
      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        submittedPayload = Map<String, dynamic>.from(payload);
        return {
          'success': true,
          'referral': {
            'id': 'ref-clinic-001',
            'referrerPatientId': 'pat-ref-ui-1',
            'referredPatientName': payload['referredPatientName'],
            'referredPatientMobile': payload['referredPatientMobile'],
            'requiredSpecialist': payload['requiredSpecialist'],
            'clinicalComplaint': payload['clinicalComplaint'],
            'clinicId': payload['clinicId'],
            'doctorClinicName': payload['doctorClinicName'],
            'status': 'Pending',
          },
        };
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ReferAFriendScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Fill friend name & mobile
      await tester.enterText(find.byKey(const ValueKey('referral_friend_name_input')), 'Sneha Kulkarni');
      await tester.enterText(find.byKey(const ValueKey('referral_friend_mobile_input')), '9876543210');

      // Search clinic by pincode and select Smile Craft Dental Centre
      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), '560038');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final clinicCard = find.byKey(const Key('referral_clinic_result_cli-ref-2'));
      await tester.ensureVisible(clinicCard);
      await tester.tap(clinicCard);
      await tester.pumpAndSettle();

      // Verify Selected Clinic banner auto-populated
      expect(find.byKey(const Key('referral_selected_summary_card')), findsOneWidget);
      expect(find.text('SELECTED CLINIC'), findsOneWidget);

      // Tap Send referral -> confirm -> verify clinicId submitted cleanly
      await tester.tap(find.text('Send referral'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_confirmation_dialog')), findsOneWidget);
      expect(find.text('Clinic: Smile Craft Dental Centre'), findsOneWidget);

      await tester.tap(find.byKey(const Key('referral_confirm_submit_button')));
      await tester.pumpAndSettle();

      expect(submittedPayload, isNotNull);
      expect(submittedPayload!['clinicId'], equals('cli-ref-2'));
      expect(submittedPayload!['doctorClinicName'], equals('Smile Craft Dental Centre'));
      expect(submittedPayload!['doctorId'], isNull);
      expect(find.text('Referral Sent!'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. Selecting a Doctor retains existing doctor referral workflow with doctorId & clinicId populated', (tester) async {
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? submittedPayload;
      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        submittedPayload = Map<String, dynamic>.from(payload);
        return {
          'success': true,
          'referral': {
            'id': 'ref-doc-001',
            'referrerPatientId': 'pat-ref-ui-1',
            'referredPatientName': payload['referredPatientName'],
            'referredPatientMobile': payload['referredPatientMobile'],
            'requiredSpecialist': payload['requiredSpecialist'],
            'clinicalComplaint': payload['clinicalComplaint'],
            'doctorId': payload['doctorId'],
            'clinicId': payload['clinicId'],
            'doctorName': payload['doctorName'],
            'status': 'Pending',
          },
        };
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ReferAFriendScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('referral_friend_name_input')), 'Amit Verma');
      await tester.enterText(find.byKey(const ValueKey('referral_friend_mobile_input')), '9876512345');

      // Search doctor by address and select Dr. Kavitha Narayanan
      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), 'Banjara Hills');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      final docCard = find.byKey(const Key('referral_doctor_result_doc-ref-1'));
      await tester.ensureVisible(docCard);
      await tester.tap(docCard);
      await tester.pumpAndSettle();

      expect(find.text('SELECTED DOCTOR'), findsOneWidget);

      await tester.tap(find.text('Send referral'));
      await tester.pumpAndSettle();
      expect(find.text('Doctor: Dr. Kavitha Narayanan'), findsOneWidget);

      await tester.tap(find.byKey(const Key('referral_confirm_submit_button')));
      await tester.pumpAndSettle();

      expect(submittedPayload, isNotNull);
      expect(submittedPayload!['doctorId'], equals('doc-ref-1'));
      expect(submittedPayload!['clinicId'], equals('cli-ref-1'));
      expect(find.text('Referral Sent!'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
