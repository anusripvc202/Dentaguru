import 'dart:async';
import 'dart:convert';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/widgets/whatsapp_chat_modal.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

PatientConsultationRequest _appt({
  required String id,
  required String status,
  String patientName = 'Patient',
  String patientPhone = '9876543210',
  String clinic = 'Alpha Clinic',
  String doctor = 'Dr. Sri',
}) {
  return PatientConsultationRequest(
    id: id,
    patientId: 'pat-$id',
    patientName: patientName,
    patientPhone: patientPhone,
    problemCategory: 'Consultation',
    problemDescription: '',
    severity: 'Mild',
    submittedAt: DateTime(2026, 12, 22, 10, 0),
    confirmedDate: '2026-12-25',
    confirmedTimeSlot: '10:30 AM',
    status: status,
    assignedDoctorId: 'doc-1',
    assignedDoctorName: doctor,
    assignedDoctorClinic: clinic,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    ApiService.debugSendMessageOverride = null;
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugSendMessageOverride = null;
    await PatientProblemService().clearAllData();
  });

  group('Clinic Status Counts, Chat Deduplication & WhatsApp Option', () {
    testWidgets(
      '1. Clinic Bookings displays exact live counts for EVERY supported status and WhatsApp prefills patient details',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final bookings = [
          _appt(id: 'b-pend', status: 'PENDING', patientName: 'Anu'),
          _appt(id: 'b-conf', status: 'CONFIRMED', patientName: 'Ravi', patientPhone: '9876543210'),
          _appt(id: 'b-prog', status: 'IN_PROGRESS', patientName: 'Kiran'),
          _appt(id: 'b-delay', status: 'DELAYED', patientName: 'Sita'),
          _appt(id: 'b-resched', status: 'RESCHEDULED', patientName: 'Mani'),
          _appt(id: 'b-comp', status: 'COMPLETED', patientName: 'Priya'),
          _appt(id: 'b-canc', status: 'CANCELLED', patientName: 'Raj'),
          _appt(id: 'b-rej', status: 'REJECTED', patientName: 'Neha'),
          _appt(id: 'b-nosh', status: 'NO_SHOW', patientName: 'Venu'),
          _appt(id: 'b-no-phone', status: 'CONFIRMED', patientName: 'NoPhone', patientPhone: ''),
        ];

        final counts = GsHealthClinicBookingsView.computeStatusCounts(bookings);
        expect(counts['All'], equals(10));
        expect(counts['Pending'], equals(1));
        expect(counts['Confirmed'], equals(2));
        expect(counts['In Progress'], equals(1));
        expect(counts['Delayed'], equals(1));
        expect(counts['Rescheduled'], equals(1));
        expect(counts['Completed'], equals(1));
        expect(counts['Cancelled'], equals(1));
        expect(counts['Rejected'], equals(1));
        expect(counts['No Show'], equals(1));

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: GsHealthClinicBookingsView(
                  allBookings: bookings,
                  clinicName: 'Alpha Clinic',
                  selectedFilter: 'All',
                  processingBookingIds: const {},
                  overlappingBookingIds: const {},
                  onSelectFilter: (_) {},
                  onConfirmBooking: (_) {},
                  onCancelBooking: (_) {},
                  onRefresh: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(of: find.byKey(const Key('clinic_bookings_filter_count_All')), matching: find.text('10')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: find.byKey(const Key('clinic_bookings_filter_count_Pending')), matching: find.text('1')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: find.byKey(const Key('clinic_bookings_filter_count_Confirmed')), matching: find.text('2')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: find.byKey(const Key('clinic_bookings_filter_count_Rejected')), matching: find.text('1')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // WhatsApp button with valid patient phone opens branded dialog with status, clinic, doctor, date & time
        final waBtn = find.byKey(const Key('clinic_booking_whatsapp_b-conf'));
        await tester.ensureVisible(waBtn);
        await tester.pumpAndSettle();
        await tester.tap(waBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('doctor_appt_whatsapp_dialog_b-conf')), findsOneWidget);
        expect(find.textContaining('Ravi'), findsWidgets);
        expect(find.textContaining('Alpha Clinic'), findsWidgets);
        expect(find.textContaining('Confirmed'), findsWidgets);
        await tester.tap(find.byKey(const Key('doctor_appt_wa_close_btn')));
        await tester.pumpAndSettle();
      },
    );

    test('2. clinicBookingsFor strictly prevents substring leakage between clinics', () {
      final service = PatientProblemService();
      service.addTestRequest(_appt(id: 'c1', status: 'CONFIRMED', clinic: 'Care Clinic'));
      service.addTestRequest(_appt(id: 'c2', status: 'CONFIRMED', clinic: 'Care Plus Clinic'));

      final careOnly = service.clinicBookingsFor(clinicId: 'id-care', clinicName: 'Care');
      expect(careOnly, isEmpty);

      final exactCare = service.clinicBookingsFor(clinicId: 'id-care', clinicName: 'Care Clinic');
      expect(exactCare.map((e) => e.id).toList(), equals(['c1']));
    });

    test('2b. multi-clinic doctor appointments only show under the matching clinic', () {
      final service = PatientProblemService();
      service.addTestRequest(
        PatientConsultationRequest(
          id: 'appt-clinic-a',
          patientId: 'p1',
          patientName: 'Anu',
          patientPhone: '9000000001',
          problemCategory: 'In-Person - Consultation',
          problemDescription: 'Visit at Devis Clinic',
          preferredLocation: 'Kompally',
          severity: 'Moderate',
          submittedAt: DateTime(2026, 12, 23, 10, 0),
          status: 'PENDING',
          assignedDoctorId: 'doc-multi',
          assignedDoctorName: 'Dr. Akhil',
          assignedDoctorClinic: 'Devis Clinic',
          clinicId: 'clinic-a',
        ),
      );
      service.addTestRequest(
        PatientConsultationRequest(
          id: 'appt-clinic-b',
          patientId: 'p2',
          patientName: 'Testing',
          patientPhone: '9000000002',
          problemCategory: 'In-Person - Consultation',
          problemDescription: 'Visit at Raghu Hospital',
          preferredLocation: 'Hyderabad',
          severity: 'Moderate',
          submittedAt: DateTime(2026, 12, 23, 11, 0),
          status: 'PENDING',
          assignedDoctorId: 'doc-multi',
          assignedDoctorName: 'Dr. Akhil',
          assignedDoctorClinic: 'Raghu Hospital',
          clinicId: 'clinic-b',
        ),
      );

      final clinicABookings = service.clinicBookingsFor(
        clinicId: 'clinic-a',
        clinicName: 'Devis Clinic',
      );
      expect(clinicABookings.map((e) => e.id).toList(), equals(['appt-clinic-a']));

      final clinicBBookings = service.clinicBookingsFor(
        clinicId: 'clinic-b',
        clinicName: 'Raghu Hospital',
      );
      expect(clinicBBookings.map((e) => e.id).toList(), equals(['appt-clinic-b']));
    });

    testWidgets(
      '3. WhatsAppChatModal prevents duplicate sends on rapid taps and renders each message exactly once',
      (tester) async {
        int sendCalls = 0;
        String? capturedClientMessageId;
        final gate = Completer<http.Response>();

        ApiService.debugHttpClient = MockClient((req) async {
          if (req.url.path.contains('/chat/messages')) {
            return http.Response(jsonEncode({'success': true, 'messages': []}), 200);
          }
          if (req.url.path.contains('/chat/send')) {
            sendCalls++;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            capturedClientMessageId = body['clientMessageId']?.toString();
            return gate.future;
          }
          return http.Response(jsonEncode({'success': true}), 200);
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: WhatsAppChatModal(
                  patientName: 'Anu',
                  doctorName: 'Dr. Sri',
                  currentUserRole: 'Clinic',
                  patientId: '11111111-1111-4111-8111-111111111111',
                  doctorId: '22222222-2222-4222-8222-222222222222',
                  clinicName: 'Alpha Clinic',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await tester.enterText(find.byType(TextField), 'Single message check');
        // Rapid double-tap on Send button
        await tester.tap(find.byKey(const Key('whatsapp_chat_send_btn')));
        await tester.tap(find.byKey(const Key('whatsapp_chat_send_btn')), warnIfMissed: false);
        await tester.pump();

        expect(sendCalls, equals(1));
        expect(capturedClientMessageId?.isNotEmpty, isTrue);

        gate.complete(
          http.Response(
            jsonEncode({
              'success': true,
              'chat': {
                'id': 'srv-msg-1',
                'room_id': 'CHAT_11111111_1111_4111_8111_111111111111_22222222_2222_4222_8222_222222222222',
                'sender_id': 'clinic-1',
                'message': 'Single message check',
                'type': 'clinic',
                'read': false,
                'created_at': DateTime.now().toIso8601String(),
              },
            }),
            201,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Single message check'), findsOneWidget);
      },
    );

    test('4. ApiService.sendMessage does NOT fall back to duplicate Supabase insert on HTTP 500', () async {
      int httpPosts = 0;
      ApiService.debugHttpClient = MockClient((req) async {
        httpPosts++;
        return http.Response(jsonEncode({'success': false, 'message': 'Temporary server error'}), 500);
      });

      final res = await ApiService().sendMessage(
        senderId: '11111111-1111-4111-8111-111111111111',
        message: 'No dup on 500',
        roomId: 'CHAT_A_B',
        type: 'patient',
      );
      expect(httpPosts, equals(1));
      expect(res['success'], isFalse);
      expect(res['status'], equals(500));
    });
  });
}
