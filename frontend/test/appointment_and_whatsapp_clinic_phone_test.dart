import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/appointment_whatsapp_helper.dart';
import 'package:dentaguru/core/widgets/accepted_referral_whatsapp_dialog.dart';
import 'package:dentaguru/core/widgets/doctor_appointment_whatsapp_dialog.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/core/widgets/whatsapp_chat_modal.dart';
import 'package:dentaguru/features/patient/presentation/widgets/appointment_management_dialog.dart';

void main() {
  group('Appointments & WhatsApp Clinic Contact Visibility', () {
    test('PatientConsultationRequest.displayClinicPhone uses public clinic phone and never doctor personal phone', () {
      final appt = PatientConsultationRequest(
        id: 'appt-1',
        patientName: 'Ravi Kumar',
        patientPhone: '9000011111',
        problemCategory: 'Cardiology',
        problemDescription: 'Routine checkup',
        severity: 'Moderate',
        submittedAt: DateTime(2026, 12, 4, 10, 0),
        status: 'CONFIRMED',
        assignedDoctorName: 'Dr. jai',
        assignedDoctorClinic: 'Jai Heart Care',
        clinicPhone: '+91 8985732912',
        assignedDoctorPhone: '8985732911', // private doctor phone must not override clinicPhone
      );
      expect(appt.displayClinicPhone, '+91 8985732912');

      final apptNoClinicPhone = PatientConsultationRequest(
        id: 'appt-2',
        patientName: 'Ravi Kumar',
        patientPhone: '9000011111',
        problemCategory: 'General',
        problemDescription: 'Checkup',
        severity: 'Mild',
        submittedAt: DateTime(2026, 12, 4, 10, 0),
        status: 'CONFIRMED',
        assignedDoctorName: 'Dr. Legacy',
        assignedDoctorClinic: 'Unknown Solo Practice',
        assignedDoctorPhone: '9777766666',
      );
      expect(apptNoClinicPhone.displayClinicPhone, '');
    });

    testWidgets('AppointmentManagementDialog shows Clinic Contact cleanly without overflow', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final appt = PatientConsultationRequest(
        id: 'appt-ui-1',
        patientName: 'Ravi Kumar',
        patientPhone: '9000011111',
        problemCategory: 'Cardiology',
        problemDescription: 'Chest review',
        severity: 'Moderate',
        submittedAt: DateTime(2026, 12, 4, 10, 0),
        status: 'CONFIRMED',
        assignedDoctorName: 'Dr. jai',
        assignedDoctorClinic: 'Jai Heart Care',
        clinicPhone: '+91 8985732912',
        confirmedDate: '2026-12-10',
        confirmedTimeSlot: '10:30 AM',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppointmentManagementDialog(appointment: appt),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Clinic Contact: +91 8985732912', findRichText: true), findsOneWidget);
      expect(find.textContaining('8985732911', findRichText: true), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AcceptedReferralWhatsAppDialog displays Clinic Contact in summary and message preview', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final referral = PatientReferral(
        id: 'ref-wa-1',
        referralCode: 'REF-20261204-001',
        referrerPatientId: 'pat-a',
        referrerPatientName: 'Referrer A',
        referredPatientName: 'Ravi Kumar',
        referredPatientMobile: '9000011111',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Follow up',
        doctorId: 'doc-1',
        doctorName: 'Dr. jai',
        doctorSpecialty: 'Cardiology',
        doctorClinicName: 'Jai Heart Care',
        destinationClinicName: 'Jai Heart Care',
        destinationClinicAddress: 'Banjara Hills, Hyderabad',
        destinationClinicPhone: '+91 8985732912',
        status: 'Accepted',
        appointmentId: 'APPT-999',
        appointmentDate: '2026-12-10',
        appointmentTime: '10:30 AM',
        appointmentConsultationMode: 'In-Person',
        whatsappProviderConfigured: true,
        referralDate: DateTime(2026, 12, 4),
        createdAt: DateTime(2026, 12, 4),
        updatedAt: DateTime(2026, 12, 4),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AcceptedReferralWhatsAppDialog(
              referral: referral,
              onSendOverride: ({
                required String referralId,
                required String message,
                required bool whatsappConsent,
                String? deliveryMode,
              }) async =>
                  {'success': true, 'whatsappStatus': 'Sent'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Summary card displays Clinic Contact number
      expect(find.byKey(const Key('wa_clinic_contact_ref-wa-1')), findsOneWidget);
      expect(find.text('+91 8985732912'), findsOneWidget);

      // Message preview is visible by default and includes Clinic Contact
      expect(find.textContaining('Clinic Contact: +91 8985732912'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ReferralDetailsContent displays Clinic Contact inside WhatsApp Notification Status section', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final referral = PatientReferral(
        id: 'ref-det-1',
        referralCode: 'REF-20261204-002',
        referrerPatientId: 'pat-a',
        referrerPatientName: 'Referrer A',
        referredPatientName: 'Ravi Kumar',
        referredPatientMobile: '9000011111',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Follow up',
        doctorId: 'doc-1',
        doctorName: 'Dr. jai',
        doctorSpecialty: 'Cardiology',
        doctorClinicName: 'Jai Heart Care',
        destinationClinicName: 'Jai Heart Care',
        destinationClinicPhone: '+91 8985732912',
        status: 'Accepted',
        whatsappStatus: 'Sent',
        referralDate: DateTime(2026, 12, 4),
        createdAt: DateTime(2026, 12, 4),
        updatedAt: DateTime(2026, 12, 4),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReferralDetailsContent(referral: referral),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('details_whatsapp_clinic_phone_ref-det-1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('WhatsAppChatModal header displays Clinic Contact number', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: WhatsAppChatModal(
              patientName: 'Ravi Kumar',
              doctorName: 'Dr. jai',
              currentUserRole: 'Patient',
              clinicName: 'Jai Heart Care',
              clinicPhone: '+91 8985732912',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('whatsapp_chat_clinic_phone')), findsOneWidget);
      expect(find.text('Clinic Contact: +91 8985732912'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('AppointmentWhatsAppHelper formats patient mobile and builds direct wa.me URI with clinic contact', () async {
      expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('9063663180'), '919063663180');
      expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('+91 9063663180'), '919063663180');
      expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('09063663180'), '919063663180');
      expect(AppointmentWhatsAppHelper.formatWhatsAppDigits('123'), '');

      final msg = AppointmentWhatsAppHelper.buildDoctorAppointmentMessage(
        patientName: 'anu',
        doctorName: 'Dr. jai',
        clinicName: 'jais clinic',
        clinicContactNumber: '+91 8985732912',
        appointmentDate: '5 Dec 2026',
        appointmentTime: '10:30 AM',
        consultationMode: 'In-Person',
        problemCategory: 'In-Person - Chest Pain',
        statusLabel: 'Confirmed',
      );
      expect(msg, contains('*GS HEALTH*'));
      expect(msg, contains('Smile • Care • Live Better'));
      expect(msg, contains('Hello anu,'));
      expect(msg, contains('Clinic: jais clinic'));
      expect(msg, contains('Clinic Contact: +91 8985732912'));
      expect(msg, contains('Date: 5 Dec 2026'));
      expect(msg, contains('Time: 10:30 AM'));
      expect(msg, isNot(contains('8985732911')));

      final msgWithOgUrl = AppointmentWhatsAppHelper.buildDoctorAppointmentMessage(
        patientName: 'anu',
        doctorName: 'Dr. jai',
        clinicName: 'jais clinic',
        clinicContactNumber: '+91 8985732912',
        appointmentDate: '5 Dec 2026',
        appointmentTime: '10:30 AM',
        consultationMode: 'In-Person',
        brandPreviewUrlOverride: 'https://dentaguru-backend-test.onrender.com/gs-health',
      );
      expect(msgWithOgUrl, contains('https://dentaguru-backend-test.onrender.com/gs-health'));

      Uri? capturedUri;
      AppointmentWhatsAppHelper.debugLaunchOverride = (uri) async {
        capturedUri = uri;
        return true;
      };
      addTearDown(() => AppointmentWhatsAppHelper.debugLaunchOverride = null);

      final ok = await AppointmentWhatsAppHelper.launchDirectWhatsApp(
        patientPhone: '+91 9063663180',
        message: msg,
      );
      expect(ok, isTrue);
      expect(capturedUri, isNotNull);
      expect(capturedUri!.host, 'wa.me');
      expect(capturedUri!.path, '/919063663180');
      expect(capturedUri!.queryParameters['text'], contains('Clinic Contact: +91 8985732912'));
    });

    testWidgets('DoctorAppointmentWhatsAppDialog displays GS Health logo and launches direct patient WhatsApp', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Uri? capturedUri;
      AppointmentWhatsAppHelper.debugLaunchOverride = (uri) async {
        capturedUri = uri;
        return true;
      };
      addTearDown(() => AppointmentWhatsAppHelper.debugLaunchOverride = null);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DoctorAppointmentWhatsAppDialog(
              appointmentId: 'appt-wa-logo-1',
              patientName: 'anu',
              patientPhone: '+91 9063663180',
              doctorName: 'Dr. jai',
              clinicName: 'jais clinic',
              clinicContactNumber: '+91 8985732912',
              appointmentDate: '5 Dec 2026',
              appointmentTime: '10:00 AM',
              consultationMode: 'In-Person',
              problemCategory: 'In-Person - Chest Pain',
              statusLabel: 'Confirmed',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('doctor_appt_wa_gs_logo_appt-wa-logo-1')), findsOneWidget);
      expect(find.byKey(const Key('doctor_appt_wa_download_logo_btn_appt-wa-logo-1')), findsOneWidget);
      expect(find.textContaining('*GS HEALTH*'), findsOneWidget);
      expect(find.textContaining('Clinic Contact: +91 8985732912'), findsOneWidget);

      await tester.tap(find.byKey(const Key('doctor_appt_wa_send_btn_appt-wa-logo-1')));
      await tester.pumpAndSettle();

      expect(capturedUri, isNotNull);
      expect(capturedUri!.host, 'wa.me');
      expect(capturedUri!.path, '/919063663180');
      expect(capturedUri!.queryParameters['text'], contains('*GS HEALTH*'));
      expect(capturedUri!.queryParameters['text'], contains('Clinic Contact: +91 8985732912'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('DoctorAppointmentWhatsAppDialog auto-includes clinic location and Google Maps link', (tester) async {
      final service = PatientProblemService();
      service.setClinicsForTesting([
        ClinicModel(
          id: 'clinic-srinus-1',
          clinicName: 'srinus clinic',
          location: 'Kakaji Colony, Hanumakonda',
          clinicAddress: '6-2-65, Kakaji Colony',
          city: 'Hanumakonda',
          state: 'Telangana',
          pincode: '506001',
          latitude: 18.0056,
          longitude: 79.5612,
          phone: '+91 9063296182',
        ),
      ]);
      addTearDown(() => service.setClinicsForTesting([]));

      Uri? capturedUri;
      AppointmentWhatsAppHelper.debugLaunchOverride = (uri) async {
        capturedUri = uri;
        return true;
      };
      addTearDown(() => AppointmentWhatsAppHelper.debugLaunchOverride = null);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DoctorAppointmentWhatsAppDialog(
              appointmentId: 'appt-wa-loc-1',
              patientName: 'Anusha',
              patientPhone: '9063663180',
              doctorName: 'Dr. raghava',
              clinicName: 'srinus clinic',
              clinicContactNumber: '+91 9063296182',
              appointmentDate: 'Thu, 24 Dec',
              appointmentTime: '10:00 AM',
              consultationMode: 'IN-CLINIC',
              problemCategory: 'In-Person - Rashes',
              statusLabel: 'Confirmed',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Location: 6-2-65, Kakaji Colony, Hanumakonda, Telangana, 506001'), findsOneWidget);
      expect(find.textContaining('Google Maps: https://www.google.com/maps/'), findsOneWidget);

      await tester.tap(find.byKey(const Key('doctor_appt_wa_send_btn_appt-wa-loc-1')));
      await tester.pumpAndSettle();

      final sentText = capturedUri!.queryParameters['text']!;
      expect(sentText, contains('Location: 6-2-65, Kakaji Colony, Hanumakonda, Telangana, 506001'));
      expect(sentText, contains('Google Maps: https://www.google.com/maps/'));
      expect(tester.takeException(), isNull);
    });
  });
}
