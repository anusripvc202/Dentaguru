import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/clinic_directions_helper.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    ReferralDetailsSheet.debugPhoneCallOverride = null;
  });

  tearDown(() {
    ClinicDirectionsHelper.debugLaunchUriOverride = null;
    ReferralDetailsSheet.debugPhoneCallOverride = null;
  });

  testWidgets(
    'Referral Details displays all 7 sections in exact order with actual Destination Clinic address, Call buttons, Open in Maps & truthful WhatsApp status',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Uri? launchedMapsUri;
      final calledPhones = <String>[];
      ClinicDirectionsHelper.debugLaunchUriOverride = (uri) async {
        launchedMapsUri = uri;
        return true;
      };
      ReferralDetailsSheet.debugPhoneCallOverride = (phone, label) async {
        calledPhones.add('$label:$phone');
        return true;
      };

      final ref = PatientReferral(
        id: 'ref-anu-nandu-01',
        referralCode: 'REF-20261202-4B7C2B',
        referrerPatientId: 'user-anu',
        referrerPatientName: 'Anu',
        referrerPatientPhone: '9063663180',
        referrerType: 'Patient',
        referredPatientName: 'Nandu',
        referredPatientMobile: '8618037187',
        referredPatientCity: 'Visakhapatnam',
        requiredSpecialist: 'Neurology',
        clinicalComplaint: 'Referral consultation with Dr. Sri',
        doctorId: 'doc-sri',
        doctorName: 'Dr. Sri',
        doctorSpecialty: 'Neurology',
        doctorPhone: '9848011223',
        clinicId: 'clinic-care-vizag',
        destinationClinicName: 'CARE Hospitals Visakhapatnam',
        destinationClinicAddress: '10-50-11/5, Waltair Main Rd, Ram Nagar, Visakhapatnam, Andhra Pradesh 530002',
        destinationClinicBuildingStreet: '10-50-11/5, Waltair Main Rd',
        destinationClinicAreaLocality: 'Ram Nagar',
        destinationClinicCity: 'Visakhapatnam',
        destinationClinicDistrict: 'Visakhapatnam',
        destinationClinicState: 'Andhra Pradesh',
        destinationClinicPincode: '530002',
        destinationClinicPhone: '8916165656',
        destinationClinicLatitude: 17.718619,
        destinationClinicLongitude: 83.310821,
        destinationClinicPlaceId: 'ChIJ_vtz_care_07',
        status: 'Contacted',
        whatsappStatus: 'Sent',
        whatsappRecipient: '+918618037187',
        whatsappMessageId: 'wamid.test_001',
        whatsappProvider: 'meta_cloud_api',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReferralDetailsContent(
              referral: ref,
              isAdminView: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify exact 7-section top-to-bottom order
      final y1 = tester.getTopLeft(find.byKey(const Key('referral_section_patient'))).dy;
      final y2 = tester.getTopLeft(find.byKey(const Key('referral_section_referrer'))).dy;
      final y3 = tester.getTopLeft(find.byKey(const Key('referral_section_doctor'))).dy;
      final y4 = tester.getTopLeft(find.byKey(const Key('referral_section_clinic'))).dy;
      final y5 = tester.getTopLeft(find.byKey(const Key('referral_section_clinical_notes'))).dy;
      final y6 = tester.getTopLeft(find.byKey(const Key('referral_section_status'))).dy;
      final y7 = tester.getTopLeft(find.byKey(const Key('referral_section_whatsapp'))).dy;

      expect(y1 < y2, isTrue);
      expect(y2 < y3, isTrue);
      expect(y3 < y4, isTrue);
      expect(y4 < y5, isTrue);
      expect(y5 < y6, isTrue);
      expect(y6 < y7, isTrue);

      // Verify actual destination clinic details & doctor details
      expect(find.text('CARE Hospitals Visakhapatnam'), findsOneWidget);
      expect(find.textContaining('Waltair Main Rd, Ram Nagar'), findsAtLeastNWidgets(1));
      expect(find.text('Andhra Pradesh'), findsOneWidget);
      expect(find.text('530002'), findsOneWidget);
      expect(find.text('Dr. Sri'), findsOneWidget);

      // Verify truthful WhatsApp status: Sent MUST NOT claim Delivered!
      expect(find.text('Sent (Awaiting Delivery Confirmation)'), findsOneWidget);
      expect(find.text('+918618037187'), findsOneWidget);
      expect(find.text('wamid.test_001'), findsOneWidget);

      // Verify Call Doctor, Call Clinic, and Open in Maps actions
      final callDocBtn = find.byKey(const Key('details_call_doctor_btn_ref-anu-nandu-01'));
      await tester.ensureVisible(callDocBtn);
      await tester.tap(callDocBtn);
      final callClinicBtn = find.byKey(const Key('details_call_clinic_btn_ref-anu-nandu-01'));
      await tester.ensureVisible(callClinicBtn);
      await tester.tap(callClinicBtn);
      final openMapsBtn = find.byKey(const Key('details_open_maps_btn_ref-anu-nandu-01'));
      await tester.ensureVisible(openMapsBtn);
      await tester.tap(openMapsBtn);
      await tester.pumpAndSettle();

      expect(calledPhones, contains('Dr. Sri:9848011223'));
      expect(calledPhones, contains('CARE Hospitals Visakhapatnam:8916165656'));
      expect(launchedMapsUri, isNotNull);
      expect(launchedMapsUri!.host, equals('www.google.com'));
      expect(launchedMapsUri!.queryParameters['query_place_id'], equals('ChIJ_vtz_care_07'));
    },
  );

  testWidgets(
    'Referral Details shows "Clinic Address Not Available" when missing and NEVER substitutes referring clinic address',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final referringClinic = ClinicModel(
        id: 'clinic-ref-01',
        clinicName: 'Referring Clinic Wrong Address',
        location: 'Wrong Referring Street, Hyderabad',
        clinicAddress: 'Wrong Referring Street, Hyderabad',
      );

      final ref = PatientReferral(
        id: 'ref-no-addr-02',
        referralCode: 'REF-20261202-NOADDR',
        referrerPatientId: 'clinic-ref-01',
        referringClinicId: 'clinic-ref-01',
        referrerPatientName: 'Referring Clinic Wrong Address',
        referrerType: 'Clinic',
        referredPatientName: 'Nandu',
        referredPatientMobile: '8618037187',
        requiredSpecialist: 'Neurology',
        clinicalComplaint: 'Consultation needed',
        doctorName: 'Dr. Sri',
        clinicId: 'clinic-ref-01', // Same ID guard: must NEVER adopt referring clinic address!
        status: 'Pending',
        whatsappStatus: 'Failed',
        whatsappError: 'Provider timeout',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReferralDetailsContent(
                referral: ref,
                availableClinics: [referringClinic],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Clinic Address Not Available'), findsOneWidget);
      expect(find.textContaining('Wrong Referring Street'), findsNothing);
      expect(find.text('Failed'), findsOneWidget);
      expect(find.text('Provider timeout'), findsOneWidget);
    },
  );
}
