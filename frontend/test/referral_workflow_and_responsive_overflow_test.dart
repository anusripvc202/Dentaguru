import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/models/doctor_availability.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/features/admin/presentation/screens/admin_referrals_screen.dart';
import 'package:dentaguru/features/admin/presentation/widgets/doctor_assignment_wizard_dialog.dart';
import 'package:dentaguru/features/auth/presentation/screens/auth_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_profile_completion_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = PatientProblemService();

  final testClinic = ClinicModel(
    id: 'clinic-chennai-1',
    userId: 'clinic-u-1',
    clinicName: 'Apollo Dental Specialty Centre Chennai',
    location: '42 Greams Road, Thousand Lights, Chennai',
    city: 'Chennai',
    state: 'Tamil Nadu',
    pincode: '600006',
    phone: '9888800002',
  );

  final testDoctor = DoctorModel(
    id: 'doc-kavya-1',
    userId: 'doc-u-1',
    name: 'Dr. Kavya Rao',
    email: 'kavya.rao@gshealth.test',
    specialty: 'Orthodontics',
    qualification: 'MDS Orthodontics',
    experienceYears: 12,
    reviewCount: 48,
    consultationFee: '',
    nextAvailableSlots: const ['10:00 AM', '11:00 AM', '02:00 PM'],
    clinicId: 'clinic-chennai-1',
    clinicName: 'Apollo Dental Specialty Centre Chennai',
    clinicAddress: '42 Greams Road, Thousand Lights, Chennai, Tamil Nadu 600006',
    city: 'Chennai',
    state: 'Tamil Nadu',
    pincode: '600006',
    phone: '9888800001',
    status: 'Available',
    onlineConsultationEnabled: true,
    inPersonConsultationEnabled: true,
    languages: const ['English', 'Tamil'],
    rating: 4.9,
  );

  final testAvailability = DoctorAvailabilityModel(
    dentistId: 'doc-kavya-1',
    date: '2026-12-08',
    dayOfWeek: 'Tuesday',
    startTime: '09:00 AM',
    endTime: '05:00 PM',
    slotDurationMinutes: 30,
    consultationType: 'In-Person',
    consultationDurationMinutes: 30,
    bufferMinutes: 10,
    allSlots: const ['09:00 AM', '10:00 AM', '11:00 AM', '02:00 PM'],
    bookedSlots: const ['09:00 AM'],
    lockedSlots: const [],
    availableSlots: const ['10:00 AM', '11:00 AM', '02:00 PM'],
    isWorkingDay: true,
    modeEnabled: true,
    isBlocked: false,
  );

  final testRequest = PatientConsultationRequest(
    id: 'REQ-1001',
    patientId: 'pat-b',
    patientName: 'Priya Subramanian',
    patientPhone: '9876543210',
    problemCategory: 'Orthodontics',
    problemDescription: 'Crowded lower teeth and jaw alignment consultation requested.',
    severity: 'Moderate',
    submittedAt: DateTime(2026, 12, 3, 10, 0),
    city: 'Tiruchirappalli',
    state: 'Tamil Nadu',
    pincode: '620001',
    preferredDoctorName: 'Dr. Kavya Rao',
  );

  final testReferral = PatientReferral(
    id: 'ref-e2e-1',
    referralCode: 'REF-20261203-ABC123',
    referrerPatientId: 'pat-a',
    referrerPatientName: 'Ananya Krishnan',
    referrerPatientPhone: '9000000001',
    referrerType: 'Patient',
    referredPatientId: 'pat-b',
    referredPatientName: 'Priya Subramanian',
    referredPatientMobile: '9876543210',
    referredPatientCity: 'Tiruchirappalli',
    referredPatientPincode: '620001',
    requiredSpecialist: 'Orthodontics',
    clinicalComplaint: 'Braces consultation',
    preferredAppointmentDate: '2026-12-08',
    preferredAppointmentTime: '10:00 AM',
    consultationMode: 'In-Person',
    doctorId: 'doc-kavya-1',
    clinicId: 'clinic-chennai-1',
    doctorName: 'Dr. Kavya Rao',
    doctorSpecialty: 'Orthodontics',
    doctorClinicName: 'Apollo Dental Specialty Centre Chennai',
    destinationClinicName: 'Apollo Dental Specialty Centre Chennai',
    destinationClinicAddress: '42 Greams Road, Thousand Lights, Chennai, Tamil Nadu 600006',
    status: 'Pending',
    whatsappStatus: 'Sent',
    whatsappRecipient: '+919876543210',
    whatsappDeliverySummary: const {
      'patient': {'whatsappStatus': 'Sent', 'recipient': '+919876543210'},
      'doctor': {'whatsappStatus': 'Sent', 'recipient': '+919888800001'},
      'clinic': {'whatsappStatus': 'Sent', 'recipient': '+919888800002'},
      'admin': {'whatsappStatus': 'Sent', 'recipient': '+919900112233'},
    },
  );

  setUp(() {
    service.setDoctorsForTesting([testDoctor]);
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  tearDown(() {
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  Future<void> pumpWithViewport(
    WidgetTester tester,
    Widget child, {
    required Size size,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      errors.add(details);
    };
    try {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey('app_${size.width}_${size.height}_${child.runtimeType}_${child.key}'),
          home: MediaQuery(
            data: MediaQueryData(
              size: size,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
    } finally {
      FlutterError.onError = prevHandler;
    }

    final overflowErrors = errors
        .where((e) => e.exceptionAsString().contains('RenderFlex overflowed') || e.exceptionAsString().contains('OVERFLOWING'))
        .toList();
    expect(
      overflowErrors,
      isEmpty,
      reason: 'Overflow detected at $size (scale=$textScale): ${overflowErrors.map((e) => e.exceptionAsString()).join('\n')}',
    );
  }

  testWidgets('1. 4-Step DoctorAssignmentWizardDialog completes Steps 1->2->3->4 without overflow on Small/Medium/Large Android screens', (tester) async {
    for (final size in const [Size(320, 640), Size(390, 844), Size(430, 932)]) {
      Map<String, dynamic>? capturedDispatch;

      await pumpWithViewport(
        tester,
        Scaffold(
          body: DoctorAssignmentWizardDialog(
            key: ValueKey('wizard_${size.width.toInt()}'),
            request: testRequest,
            preSelectedDoctor: testDoctor,
            availabilityLoader: (_, __, ___) async => testAvailability,
            blockedDatesLoader: (_) async => const [],
            onDispatchOverride: ({
              required doctor,
              required adminNotes,
              preferredDate,
              preferredTime,
              consultationMode,
              sendReferralRequest = true,
            }) async {
              capturedDispatch = {
                'doctorId': doctor.id,
                'preferredDate': preferredDate,
                'preferredTime': preferredTime,
                'consultationMode': consultationMode,
                'sendReferralRequest': sendReferralRequest,
              };
              return {'success': true};
            },
          ),
        ),
        size: size,
        textScale: size.width <= 320 ? 1.15 : 1.0,
      );

      // Step 1: Full patient location & pincode visible (not truncated)
      expect(find.textContaining('Tiruchirappalli'), findsOneWidget);
      expect(find.textContaining('PIN: 620001'), findsOneWidget);

      // Navigate Step 1 -> Step 2 (Clinic & Doctor)
      await tester.tap(find.byKey(const Key('wizard_step1_next_btn')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('wizard_doctor_search_field')), findsOneWidget);
      expect(find.byKey(const Key('wizard_patient_full_location')), findsOneWidget);

      // Verify Back and Next buttons do NOT overlap horizontally
      final backRect = tester.getRect(find.byKey(const Key('wizard_step2_back_btn')));
      final nextRect = tester.getRect(find.byKey(const Key('wizard_step2_next_btn')));
      expect(backRect.right <= nextRect.left, isTrue, reason: 'Step 2 Back and Next buttons must not overlap at $size');

      // Navigate Step 2 -> Step 3 (Date & Time Availability)
      await tester.tap(find.byKey(const Key('wizard_step2_next_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));

      // Verify real-time Smart Time Slots appear: 10:00 AM open, 09:00 AM booked/disabled
      await tester.ensureVisible(find.byKey(const Key('referral_slot_10:00_AM')));
      expect(find.text('10:00 AM'), findsOneWidget);
      expect(find.text('Booked'), findsOneWidget);

      // Select 10:00 AM slot
      await tester.tap(find.byKey(const Key('referral_slot_10:00_AM')));
      await tester.pump(const Duration(milliseconds: 200));

      // Navigate Step 3 -> Step 4 (Review & Dispatch)
      await tester.tap(find.byKey(const Key('wizard_step3_next_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Send Referral Request'), findsOneWidget);
      expect(find.byKey(const Key('wizard_edit_doctor_btn')), findsOneWidget);
      expect(find.byKey(const Key('wizard_change_slot_btn')), findsOneWidget);
      expect(find.byKey(const Key('wizard_step4_cancel_btn')), findsOneWidget);

      // Dispatch
      await tester.tap(find.byKey(const Key('wizard_send_referral_btn')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(capturedDispatch, isNotNull);
      expect(capturedDispatch!['doctorId'], 'doc-kavya-1');
      expect(capturedDispatch!['preferredTime'], '10:00 AM');
      expect(capturedDispatch!['consultationMode'], 'In-Person');
    }
  });

  testWidgets('2. ReferralDetailsContent shows preferred slot & per-recipient WhatsApp delivery statuses with zero overflow on 320px screen', (tester) async {
    await pumpWithViewport(
      tester,
      Scaffold(
        body: ReferralDetailsContent(
          referral: testReferral,
          isAdminView: true,
          availableClinics: [testClinic],
        ),
      ),
      size: const Size(320, 640),
      textScale: 1.2,
    );

    expect(find.text('REF-20261203-ABC123'), findsOneWidget);
    expect(find.textContaining('2026-12-08 • 10:00 AM (In-Person)'), findsOneWidget);
    expect(find.text('Recipient Delivery Breakdown'), findsOneWidget);
    expect(find.textContaining('Sent (Awaiting Delivery Confirmation)'), findsOneWidget);
  });

  testWidgets('3. App-wide responsive overflow audit across core screens on Small (320x640), Medium (390x844), and Large (430x932) viewports', (tester) async {
    final screens = <String, Widget Function()>{
      'ReferAFriendScreen': () => ReferAFriendScreen(preselectedDoctor: testDoctor),
      'AdminReferralsScreen': () => const AdminReferralsScreen(),
      'FindDoctorsScreen': () => const FindDoctorsScreen(),
      'AuthScreen': () => const AuthScreen(),
      'PatientProfileCompletionScreen': () => const PatientProfileCompletionScreen(),
    };

    for (final entry in screens.entries) {
      for (final size in const [Size(320, 640), Size(390, 844), Size(430, 932)]) {
        await pumpWithViewport(tester, entry.value(), size: size);
      }
    }
  });
}
