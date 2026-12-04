import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/widgets/accepted_referral_whatsapp_dialog.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PatientReferral makeReferral({
    required String status,
    String whatsappStatus = 'Pending',
    DateTime? whatsappSentAt,
    String appointmentStatus = '',
    String? appointmentId,
    bool? whatsappProviderConfigured,
    String whatsappDeliveryMethod = '',
    String whatsappApiResponse = '',
    String? whatsappFailureReason,
  }) {
    return PatientReferral(
      id: 'ref-wa-1',
      referralCode: 'REF-20261204-WA01',
      referrerPatientId: 'pat-a',
      referrerPatientName: 'Referring Patient A',
      referrerPatientPhone: '9000000001',
      referrerType: 'Patient',
      referredPatientId: 'pat-b',
      referredPatientName: 'Priya Subramanian',
      referredPatientMobile: '9876543210',
      requiredSpecialist: 'Orthodontics',
      clinicalComplaint: 'Braces alignment check',
      preferredAppointmentDate: '2026-12-08',
      preferredAppointmentTime: '10:30 AM',
      consultationMode: 'In-Person',
      appointmentId: appointmentId,
      appointmentStatus: appointmentStatus,
      appointmentDate: '2026-12-08',
      appointmentTime: '10:30 AM',
      appointmentConsultationMode: 'In-Person',
      acceptedByDoctorId: status == 'Accepted' ? 'doc-1' : null,
      acceptedByDoctorName: status == 'Accepted' ? 'Dr. Kavya Rao' : '',
      doctorId: 'doc-1',
      clinicId: 'clinic-1',
      doctorName: 'Dr. Kavya Rao',
      doctorSpecialty: 'Orthodontics',
      doctorClinicName: 'Apollo Dental Chennai',
      destinationClinicName: 'Apollo Dental Chennai',
      destinationClinicAddress: '42 Greams Road, Thousand Lights, Chennai, Tamil Nadu 600006',
      destinationClinicMapsUrl: 'https://www.google.com/maps/search/?api=1&query=13.063500%2C80.251800',
      status: status,
      whatsappStatus: whatsappStatus,
      whatsappRecipient: '+919876543210',
      whatsappSentAt: whatsappSentAt,
      whatsappProviderConfigured: whatsappProviderConfigured,
      whatsappDeliveryMethod: whatsappDeliveryMethod,
      whatsappApiResponse: whatsappApiResponse,
      whatsappFailureReason: whatsappFailureReason,
    );
  }

  testWidgets('1. Send WhatsApp Message is HIDDEN for Pending/Rejected referrals and SHOWN only after Accepted', (tester) async {
    for (final status in const ['Pending', 'Rejected']) {
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey('details_$status'),
          home: Scaffold(
            body: ReferralDetailsContent(
              referral: makeReferral(status: status),
              isAdminView: false,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('details_send_accepted_whatsapp_btn_ref-wa-1')), findsNothing);
    }

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('details_Accepted'),
        home: Scaffold(
          body: ReferralDetailsContent(
            referral: makeReferral(
              status: 'Accepted',
              appointmentId: 'APPT-CONF-1',
              appointmentStatus: 'CONFIRMED',
            ),
            isAdminView: false,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('details_send_accepted_whatsapp_btn_ref-wa-1')), findsOneWidget);
  });

  testWidgets('2. When direct WhatsApp Business API is ready: hides Copy Message primary action, submits cleanly, prevents duplicate sends, zero overflow at 320px', (tester) async {
    int sendCallCount = 0;
    String? sentMessage;

    for (final size in const [Size(320, 640), Size(390, 844)]) {
      sendCallCount = 0;
      sentMessage = null;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final errors = <FlutterErrorDetails>[];
      final prevHandler = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);

      try {
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('wa_dialog_ready_${size.width}'),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(size.width <= 320 ? 1.15 : 1.0),
              ),
              child: Scaffold(
                body: AcceptedReferralWhatsAppDialog(
                  referral: makeReferral(
                    status: 'Accepted',
                    appointmentId: 'APPT-CONF-99',
                    appointmentStatus: 'CONFIRMED',
                    whatsappProviderConfigured: true,
                  ),
                  onConfigStatusOverride: () async => {
                    'success': true,
                    'configured': true,
                    'readyForDirectSend': true,
                  },
                  onSendOverride: ({
                    required referralId,
                    required message,
                    required whatsappConsent,
                    String? deliveryMode,
                  }) async {
                    sendCallCount++;
                    sentMessage = message;
                    return {
                      'success': true,
                      'whatsappNotification': {
                        'whatsappStatus': 'Sent',
                        'deliveryConfirmed': false,
                      },
                    };
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 200));
      } finally {
        FlutterError.onError = prevHandler;
      }

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .toList();
      expect(overflowErrors, isEmpty, reason: 'Overflow at $size: $overflowErrors');

      // Displays REFERRED patient's mobile, NEVER the referring patient's mobile
      expect(find.text('9876543210'), findsOneWidget);
      expect(find.text('9000000001'), findsNothing);

      // Direct API ready -> NO Not Configured banner and Copy Message is NOT primary
      expect(find.byKey(const Key('wa_api_ready_chip_ref-wa-1')), findsOneWidget);
      expect(find.byKey(const Key('wa_manual_fallback_card_ref-wa-1')), findsNothing);
      expect(find.byKey(const Key('wa_copy_message_btn_ref-wa-1')), findsNothing);
      expect(find.textContaining('Not Configured'), findsNothing);

      // Preview message content contains all required details
      expect(find.byKey(const Key('wa_message_preview_box_ref-wa-1')), findsOneWidget);
      expect(find.textContaining('Hello Priya Subramanian,'), findsOneWidget);
      expect(find.textContaining('Appointment Reference: APPT-CONF-99'), findsOneWidget);

      // Send WhatsApp once -> truthful submitted status (NOT Delivered!)
      await tester.tap(find.byKey(const Key('wa_send_now_btn_ref-wa-1')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(sendCallCount, 1);
      expect(sentMessage, contains('Apollo Dental Chennai'));
      expect(sentMessage, contains('2026-12-08'));
      expect(sentMessage, contains('10:30 AM'));
      expect(sentMessage, contains('Consultation: In-Person'));
      expect(sentMessage, contains('https://www.google.com/maps/search/'));
      expect(find.textContaining('WhatsApp message submitted successfully.'), findsOneWidget);

      // Repeated click MUST NOT send a second message
      await tester.tap(find.byKey(const Key('wa_send_now_btn_ref-wa-1')), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 200));
      expect(sendCallCount, 1);
    }
  });

  testWidgets('3. Fallback when WhatsApp Business API is unavailable: opens patient WhatsApp chat manually and distinguishes from API delivery', (tester) async {
    Uri? launchedUri;
    String? recordedMode;

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AcceptedReferralWhatsAppDialog(
            referral: makeReferral(
              status: 'Accepted',
              appointmentId: 'APPT-FB-1',
              appointmentStatus: 'CONFIRMED',
              whatsappProviderConfigured: false,
            ),
            onConfigStatusOverride: () async => {
              'success': true,
              'configured': false,
              'readyForDirectSend': false,
            },
            onLaunchWhatsAppOverride: (uri) async {
              launchedUri = uri;
              return true;
            },
            onSendOverride: ({
              required referralId,
              required message,
              required whatsappConsent,
              String? deliveryMode,
            }) async {
              recordedMode = deliveryMode;
              return {
                'success': true,
                'manualFallback': true,
                'whatsappNotification': {
                  'whatsappStatus': 'ManualShareOpened',
                  'deliveryConfirmed': false,
                },
              };
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    // Manual fallback card and Open in WhatsApp button are visible
    expect(find.byKey(const Key('wa_manual_fallback_card_ref-wa-1')), findsOneWidget);
    final openBtn = find.byKey(const Key('wa_open_manual_chat_btn_ref-wa-1'));
    expect(openBtn, findsOneWidget);

    await tester.ensureVisible(openBtn);
    await tester.tap(openBtn);
    await tester.pumpAndSettle(const Duration(milliseconds: 200));

    // Opens wa.me strictly for REFERRED patient mobile (+919876543210), never referrer (9000000001)
    expect(launchedUri, isNotNull);
    expect(launchedUri!.host, 'wa.me');
    expect(launchedUri!.path, '/919876543210');
    expect(launchedUri!.queryParameters['text'], contains('Hello Priya Subramanian,'));
    expect(launchedUri!.queryParameters['text'], contains('Appointment Reference: APPT-FB-1'));

    // Recorded distinctly as manual fallback, NEVER as API Sent/Delivered
    expect(recordedMode, 'manual_fallback');
    expect(find.textContaining('Manual Share (Not API Delivery)'), findsOneWidget);
  });

  testWidgets('4. Admin ReferralDetailsContent displays recipient, appointment ID, referral ID, timestamp, API response, status & failure reason', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReferralDetailsContent(
            referral: makeReferral(
              status: 'Accepted',
              whatsappStatus: 'Failed',
              whatsappSentAt: DateTime(2026, 12, 4, 10, 15),
              appointmentId: 'APPT-CONF-77',
              appointmentStatus: 'CONFIRMED',
              whatsappDeliveryMethod: 'whatsapp_business_api',
              whatsappApiResponse: 'Meta Cloud API HTTP 400: Template not approved',
              whatsappFailureReason: 'Template not approved [code 132001]',
            ),
            isAdminView: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Accepted By'), findsOneWidget);
    expect(find.text('Dr. Kavya Rao'), findsWidgets);
    expect(find.text('Appointment Status'), findsOneWidget);
    expect(find.text('CONFIRMED'), findsOneWidget);
    expect(find.text('APPT-CONF-77'), findsOneWidget);
    expect(find.text('REF-20261204-WA01'), findsWidgets);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('WhatsApp Business API'), findsOneWidget);
    expect(find.text('Meta Cloud API HTTP 400: Template not approved'), findsOneWidget);
    expect(find.text('Template not approved [code 132001]'), findsOneWidget);
    expect(find.text('Notification Time'), findsOneWidget);
    expect(find.byKey(const Key('details_send_accepted_whatsapp_btn_ref-wa-1')), findsNothing);
  });
}
