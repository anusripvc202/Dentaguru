import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final List<Uri> dialedUris = [];

  setUp(() {
    dialedUris.clear();
    debugClinicReferralCallOverride = (Uri uri) async {
      dialedUris.add(uri);
      return true;
    };
  });

  tearDown(() {
    debugClinicReferralCallOverride = null;
  });

  final sampleReferrals = <PatientReferral>[
    PatientReferral(
      id: 'ref-doc-101',
      referrerPatientId: 'doc-priya-user',
      referrerPatientName: 'Dr. Priya Nair',
      referrerPatientPhone: '9111100001',
      referrerPatientEmail: 'priya.nair@gshealth.test',
      referrerType: 'Doctor',
      referrerClinicName: 'Sunrise Dental & Health',
      referrerSpecialty: 'General Medicine',
      referredPatientId: 'PAT-101',
      referredPatientName: 'Rohan Kumar',
      referredPatientMobile: '9888800011',
      referredPatientAge: '36',
      referredPatientGender: 'Male',
      referredPatientCity: 'Hyderabad',
      requiredSpecialist: 'Cardiology',
      clinicalComplaint: 'Chest pain evaluation',
      referralReason: 'Chest pain evaluation',
      notes: 'ECG shows mild ST elevation',
      direction: 'incoming',
      destinationType: 'clinic',
      doctorName: 'Dr. Receiving Specialist',
      doctorClinicName: 'Apollo Heart Hospital',
      destinationClinicAddress: 'Hitech City, Hyderabad',
      destinationClinicPhone: '9999900000',
      status: 'Pending',
      referralDate: DateTime(2026, 12, 1, 10, 30),
    ),
    PatientReferral(
      id: 'ref-cln-102',
      referrerPatientId: 'cln-sunrise-user',
      referrerPatientName: 'Sunrise Dental & Health',
      referrerPatientPhone: '9222200002',
      referrerType: 'Clinic',
      referredPatientId: 'PAT-102',
      referredPatientName: 'Meera Iyer',
      referredPatientMobile: '9888800012',
      requiredSpecialist: 'Clinic Referral',
      clinicalComplaint: 'Tertiary ICU transfer',
      referralReason: 'Tertiary ICU transfer',
      direction: 'incoming',
      destinationType: 'clinic',
      doctorName: '',
      doctorClinicName: 'Apollo Heart Hospital',
      status: 'Accepted',
      referralDate: DateTime(2026, 12, 1, 9, 15),
    ),
    PatientReferral(
      id: 'ref-pat-103',
      referrerPatientId: 'pat-ananya-user',
      referrerPatientName: 'Ananya Sharma',
      referrerPatientPhone: '9333300003',
      referrerType: 'Patient',
      referredPatientId: 'PAT-103',
      referredPatientName: 'Karthik Reddy',
      referredPatientMobile: '9888800013',
      requiredSpecialist: 'Cardiology',
      clinicalComplaint: 'Annual heart checkup',
      referralReason: 'Annual heart checkup',
      direction: 'incoming',
      destinationType: 'clinic',
      doctorName: '',
      doctorClinicName: 'Apollo Heart Hospital',
      status: 'Pending',
      referralDate: DateTime(2026, 12, 1, 8, 45),
    ),
    PatientReferral(
      id: 'ref-leg-104',
      referrerPatientId: '',
      referrerPatientName: 'Not Available',
      referrerPatientPhone: '',
      referrerType: 'Other',
      referredPatientName: 'Legacy Patient',
      referredPatientMobile: '9888800014',
      requiredSpecialist: 'General Consultation',
      clinicalComplaint: 'Walk-in legacy referral',
      referralReason: 'Walk-in legacy referral',
      direction: 'incoming',
      destinationType: 'clinic',
      doctorName: '',
      doctorClinicName: 'Apollo Heart Hospital',
      status: 'Completed',
      referralDate: DateTime(2026, 11, 15, 11, 0),
    ),
  ];

  testWidgets('1 & 2. Clinic Referrals sheet shows complete Doctor, Clinic, Patient & Legacy referrer details, Call action launches tel: URI cleanly', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const Key('open_clinic_refs_btn'),
              onPressed: () => showClinicReferralsSheet(
                context: ctx,
                clinicName: 'Apollo Heart Hospital',
                clinicId: 'clinic-apollo',
                referrals: sampleReferrals,
                onOpenReferralDirectory: () {},
              ),
              child: const Text('Open Referrals'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('open_clinic_refs_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 1. Doctor referral card: Patient Name, Patient Phone, Referred By, Type (Doctor), Referrer Phone, Reason, Status, Call button
    expect(find.text('Rohan Kumar'), findsOneWidget);
    expect(find.textContaining('9888800011'), findsOneWidget);
    expect(find.text('Referred By: Dr. Priya Nair'), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_card_type_ref-doc-101')), findsOneWidget);
    expect(find.textContaining('9111100001'), findsOneWidget);
    expect(find.textContaining('Chest pain evaluation'), findsOneWidget);

    // Tap Call on Doctor referrer -> launches tel:9111100001
    await tester.tap(find.byKey(const Key('clinic_referral_card_call_ref-doc-101')));
    await tester.pump();
    expect(dialedUris.length, 1);
    expect(dialedUris.first.toString(), 'tel:9111100001');

    // 2. Clinic referral card: Sunrise Dental & Health + phone + Call button
    final clnCard = find.byKey(const Key('clinic_referral_card_ref-cln-102'));
    await tester.ensureVisible(clnCard);
    expect(find.text('Referred By: Sunrise Dental & Health'), findsOneWidget);
    expect(find.textContaining('9222200002'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_referral_card_call_ref-cln-102')));
    await tester.pump();
    expect(dialedUris.last.toString(), 'tel:9222200002');

    // 3. Patient referral card: Ananya Sharma + phone + Call button
    final patCard = find.byKey(const Key('clinic_referral_card_ref-pat-103'));
    await tester.scrollUntilVisible(
      patCard,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Referred By: Ananya Sharma'), findsOneWidget);
    expect(find.textContaining('9333300003'), findsOneWidget);
    await tester.tap(find.byKey(const Key('clinic_referral_card_call_ref-pat-103')));
    await tester.pump();
    expect(dialedUris.last.toString(), 'tel:9333300003');

    // 4. Legacy missing referrer -> shows Not Available & NO Call button
    final legCard = find.byKey(const Key('clinic_referral_card_ref-leg-104'));
    await tester.scrollUntilVisible(
      legCard,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Referred By: Not Available'), findsOneWidget);
    expect(find.textContaining('Referrer Phone: Not Available'), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_card_call_ref-leg-104')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Referral Details modal displays complete patient, referrer, referring clinic, destination clinic, reason/notes & Call actions on Web viewport', (tester) async {
    tester.view.physicalSize = const Size(1080, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              key: const Key('open_details_btn'),
              onPressed: () => showClinicReferralDetailsSheet(
                context: ctx,
                clinicName: 'Apollo Heart Hospital',
                ref: sampleReferrals.first,
                isOutgoing: false,
              ),
              child: const Text('Open Details'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('open_details_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('clinic_referral_details_sheet')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_details_patient_card')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_details_referrer_card')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_details_destination_card')), findsOneWidget);
    expect(find.byKey(const Key('clinic_referral_details_summary_card')), findsOneWidget);

    // Verify full details displayed
    expect(find.text('Rohan Kumar'), findsOneWidget);
    expect(find.text('Dr. Priya Nair'), findsOneWidget);
    expect(find.text('Doctor'), findsOneWidget);
    expect(find.text('9111100001'), findsOneWidget);
    expect(find.text('Sunrise Dental & Health'), findsOneWidget);
    expect(find.text('General Medicine'), findsOneWidget);
    expect(find.text('Apollo Heart Hospital'), findsOneWidget);
    expect(find.text('Hitech City, Hyderabad'), findsOneWidget);
    expect(find.text('Chest pain evaluation'), findsOneWidget);
    expect(find.text('ECG shows mild ST elevation'), findsOneWidget);

    // Call Referrer & Call Patient inside Referral Details modal
    await tester.tap(find.byKey(const Key('clinic_referral_details_call_referrer_btn')));
    await tester.pump();
    expect(dialedUris.last.toString(), 'tel:9111100001');

    await tester.tap(find.byKey(const Key('clinic_referral_details_call_patient_btn')));
    await tester.pump();
    expect(dialedUris.last.toString(), 'tel:9888800011');
    expect(tester.takeException(), isNull);
  });
}
