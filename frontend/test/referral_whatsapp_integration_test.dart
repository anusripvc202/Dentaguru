import 'dart:async';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/appointment_whatsapp_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late DoctorModel targetDoctor;
  late List<Uri> launchedUris;
  late int submitCallCount;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    await service.clearAllData();
    service.currentPatient = PatientProfile(
      id: 'pat-referrer-anu',
      name: 'Anu',
      phone: '9063663180',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500100',
    );
    targetDoctor = DoctorModel(
      id: 'doc-sri',
      userId: 'u-doc-sri',
      name: 'Dr. Sri',
      specialty: 'Neurology',
      qualification: 'MD, DM',
      clinicId: 'clinic-raghu',
      clinicName: 'Raghu Hospital',
      city: 'Hyderabad',
      pincode: '500100',
      clinicAddress: 'Kakaji Colony, Hyderabad',
      phone: '7095015195',
      clinicPhone: '7095015195',
      email: 'sri@example.com',
      status: 'Available',
      verificationStatus: 'VERIFIED',
      nextAvailableSlots: const ['03:00 PM', '04:00 PM'],
      consultationFee: '₹600',
      rating: 4.8,
      reviewCount: 24,
      experienceYears: 10,
      inPersonConsultationEnabled: true,
      onlineConsultationEnabled: true,
    );
    service.setDoctorsForTesting([targetDoctor]);
    launchedUris = [];
    submitCallCount = 0;
    AppointmentWhatsAppHelper.debugLaunchOverride = (uri) async {
      launchedUris.add(uri);
      return true;
    };
  });

  tearDown(() async {
    AppointmentWhatsAppHelper.debugLaunchOverride = null;
    ApiService.debugCreatePatientReferralOverride = null;
    await service.clearAllData();
  });

  Future<void> pumpAndFillReferralForm(
    WidgetTester tester, {
    required String patientName,
    required String patientMobile,
  }) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ReferAFriendScreen(preselectedDoctor: targetDoctor),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final nameField = find.byKey(const ValueKey('referral_friend_name_input'));
    final mobileField = find.byKey(const ValueKey('referral_friend_mobile_input'));
    await tester.ensureVisible(nameField);
    await tester.enterText(nameField, patientName);
    await tester.ensureVisible(mobileField);
    await tester.enterText(mobileField, patientMobile);
    await tester.pump(const Duration(milliseconds: 200));

    final sendBtn = find.byKey(const ValueKey('referral_send_button'));
    await tester.tap(sendBtn);
    await tester.pump(const Duration(milliseconds: 300));
  }

  test('buildReferralWhatsAppMessage includes all required details and ignores referrer phone', () {
    final msg = AppointmentWhatsAppHelper.buildReferralWhatsAppMessage(
      patientName: 'Harini',
      referrerName: 'Anu',
      doctorName: 'Dr. Sri',
      clinicName: 'Raghu Hospital',
      clinicLocation: 'Kakaji Colony, Hyderabad',
      specialty: 'Neurology',
      preferredDate: '2026-12-23',
      preferredTime: '03:00 PM',
      consultationMode: 'In-Person',
      referralId: 'REF-20261223-564DF3',
      statusLabel: 'Pending Doctor Acceptance',
    );

    expect(msg, contains('Harini'));
    expect(msg, contains('Anu'));
    expect(msg, contains('Dr. Sri'));
    expect(msg, contains('Raghu Hospital'));
    expect(msg, contains('2026-12-23 at 03:00 PM (In-Person)'));
    expect(msg, contains('REF-20261223-564DF3'));
    expect(msg, contains('Pending Doctor Acceptance'));
    expect(msg, isNot(contains('9063663180')));
  });

  test('formatWhatsAppDigits validates patient numbers strictly', () {
    expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('9876543210'), '919876543210');
    expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('+91 98765 43210'), '919876543210');
    expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('12345'), '');
    expect(AppointmentWhatsAppHelper.formatWhatsAppDigits(''), '');
    expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('5555555555'), '');
  });

  testWidgets('1. Successful patient referral auto-opens WhatsApp with referred patient number (NOT referrer) & truthful UI', (tester) async {
    ApiService.debugCreatePatientReferralOverride = ({
      required String doctorId,
      required String referredPatientMobile,
      required String referredPatientName,
      String? referrerPatientId,
    }) async {
      submitCallCount++;
      return {
        'success': true,
        'referral': {
          'id': 'ref-wa-1',
          'referralCode': 'REF-20261223-564DF3',
          'referrerName': 'Anu',
          'referrerPhone': '9063663180',
          'referredPatientName': 'Harini',
          'referredPatientMobile': '9876543211',
          'doctorId': 'doc-sri',
          'doctorName': 'Dr. Sri',
          'doctorClinicName': 'Raghu Hospital',
          'requiredSpecialist': 'Neurology',
          'status': 'Pending',
          'whatsappStatus': 'NotConfigured',
        },
      };
    };

    await pumpAndFillReferralForm(
      tester,
      patientName: 'Harini',
      patientMobile: '9876543211',
    );

    // Confirm modal appears — confirm submit
    final confirmBtn = find.byKey(const Key('referral_confirm_submit_button'));
    if (confirmBtn.evaluate().isNotEmpty) {
      await tester.tap(confirmBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(submitCallCount, 1);
    expect(find.text('Referral Sent!'), findsOneWidget);
    // Static misleading text is gone
    expect(find.textContaining('WhatsApp Status: Not Sent'), findsNothing);
    // WhatsApp button exists
    expect(find.byKey(const Key('referral_success_whatsapp_btn')), findsOneWidget);
    // Auto-opened EXACTLY ONCE with Harini's number (NEVER Anu's 9063663180)
    expect(launchedUris.length, 1);
    expect(launchedUris.first.path, '/919876543211');
    expect(launchedUris.first.toString(), isNot(contains('9063663180')));
    final text = launchedUris.first.queryParameters['text'] ?? '';
    expect(text, contains('Harini'));
    expect(text, contains('Anu'));
    expect(text, contains('Dr. Sri'));
    expect(text, contains('Raghu Hospital'));
    expect(text, contains('REF-20261223-564DF3'));
    expect(text, contains('Pending Doctor Acceptance'));
    // Truthful status (never falsely says "Delivered" or "WhatsApp Sent")
    expect(find.textContaining('tap Send inside WhatsApp'), findsOneWidget);
    expect(find.textContaining('WhatsApp Sent'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. WhatsApp not installed shows clear error and allows retry without duplicate referral', (tester) async {
    bool shouldSucceed = false;
    AppointmentWhatsAppHelper.debugLaunchOverride = (uri) async {
      launchedUris.add(uri);
      return shouldSucceed;
    };
    ApiService.debugCreatePatientReferralOverride = ({
      required String doctorId,
      required String referredPatientMobile,
      required String referredPatientName,
      String? referrerPatientId,
    }) async {
      submitCallCount++;
      return {
        'success': true,
        'referral': {
          'id': 'ref-wa-2',
          'referralCode': 'REF-20261223-RETRY1',
          'referrerName': 'Anu',
          'referrerPhone': '9063663180',
          'referredPatientName': 'Harini',
          'referredPatientMobile': '9876543211',
          'doctorId': 'doc-sri',
          'doctorName': 'Dr. Sri',
          'doctorClinicName': 'Raghu Hospital',
          'requiredSpecialist': 'Neurology',
          'status': 'Pending',
        },
      };
    };

    await pumpAndFillReferralForm(
      tester,
      patientName: 'Harini',
      patientMobile: '9876543211',
    );
    final confirmBtn = find.byKey(const Key('referral_confirm_submit_button'));
    if (confirmBtn.evaluate().isNotEmpty) {
      await tester.tap(confirmBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(find.textContaining('Could not open WhatsApp'), findsOneWidget);
    expect(submitCallCount, 1);

    // Retry succeeds on tap
    shouldSucceed = true;
    await tester.tap(find.byKey(const Key('referral_success_whatsapp_btn')));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('tap Send inside WhatsApp'), findsOneWidget);
    expect(submitCallCount, 1);
    expect(launchedUris.length, 2);
  });

  testWidgets('3. Referral API failure MUST NOT open WhatsApp', (tester) async {
    ApiService.debugCreatePatientReferralOverride = ({
      required String doctorId,
      required String referredPatientMobile,
      required String referredPatientName,
      String? referrerPatientId,
    }) async {
      submitCallCount++;
      return {
        'success': false,
        'message': 'Network error creating referral',
      };
    };

    await pumpAndFillReferralForm(
      tester,
      patientName: 'Harini',
      patientMobile: '9876543211',
    );
    final confirmBtn = find.byKey(const Key('referral_confirm_submit_button'));
    if (confirmBtn.evaluate().isNotEmpty) {
      await tester.tap(confirmBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    expect(submitCallCount, 1);
    expect(launchedUris, isEmpty);
    expect(find.text('Referral Sent!'), findsNothing);
  });

  testWidgets('4. Rapid repeated WhatsApp button taps while launching do not open duplicate WhatsApp screens', (tester) async {
    final completer = Completer<bool>();
    AppointmentWhatsAppHelper.debugLaunchOverride = (uri) {
      launchedUris.add(uri);
      return completer.future;
    };
    ApiService.debugCreatePatientReferralOverride = ({
      required String doctorId,
      required String referredPatientMobile,
      required String referredPatientName,
      String? referrerPatientId,
    }) async {
      submitCallCount++;
      return {
        'success': true,
        'referral': {
          'id': 'ref-wa-3',
          'referralCode': 'REF-20261223-DEDUP1',
          'referrerName': 'Anu',
          'referrerPhone': '9063663180',
          'referredPatientName': 'Harini',
          'referredPatientMobile': '9876543211',
          'doctorId': 'doc-sri',
          'doctorName': 'Dr. Sri',
          'doctorClinicName': 'Raghu Hospital',
          'requiredSpecialist': 'Neurology',
          'status': 'Pending',
        },
      };
    };

    await pumpAndFillReferralForm(
      tester,
      patientName: 'Harini',
      patientMobile: '9876543211',
    );
    final confirmBtn = find.byKey(const Key('referral_confirm_submit_button'));
    if (confirmBtn.evaluate().isNotEmpty) {
      await tester.tap(confirmBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    // While auto-open launch is still pending, button is disabled and cannot fire twice
    await tester.tap(find.byKey(const Key('referral_success_whatsapp_btn')), warnIfMissed: false);
    await tester.pump();
    expect(launchedUris.length, 1);
    completer.complete(true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(launchedUris.length, 1);
  });
}
