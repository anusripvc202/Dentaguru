import 'dart:convert';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/widgets/whatsapp_chat_modal.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const patId = '11111111-1111-4111-8111-111111111111';
  const docId = '22222222-2222-4222-8222-222222222222';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    ApiService.debugSendMessageOverride = null;
    ApiService.debugFetchChatMessagesOverride = null;
    ApiService.debugFetchConversationsOverride = null;
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugSendMessageOverride = null;
    ApiService.debugFetchChatMessagesOverride = null;
    ApiService.debugFetchConversationsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  group('Patient Dashboard: Chat, Cancel Visit & Upcoming Visits Fixes', () {
    test('1. ApiService chat calls route through _httpGet/_httpPost with apikey header and return real 403 status', () async {
      final capturedRequests = <http.Request>[];
      ApiService.debugHttpClient = MockClient((req) async {
        capturedRequests.add(req);
        if (req.url.path.contains('/chat/conversations')) {
          return http.Response(jsonEncode({'success': true, 'conversations': []}), 200);
        }
        if (req.url.path.contains('/chat/messages')) {
          return http.Response(jsonEncode({'success': false, 'message': 'Access Denied'}), 403);
        }
        if (req.url.path.contains('/chat/send')) {
          return http.Response(
            jsonEncode({'success': true, 'chat': {'id': 'm1', 'message': 'Hello', 'room_id': 'CHAT_A_B'}}),
            201,
          );
        }
        if (req.url.path.contains('/chat/read')) {
          return http.Response(jsonEncode({'success': true, 'updatedCount': 1}), 200);
        }
        return http.Response('{}', 200);
      });

      final api = ApiService();
      await api.fetchConversations(currentUserId: patId);
      final msgRes = await api.fetchChatMessagesWithStatus(roomId: 'CHAT_${patId}_$docId');
      final sendRes = await api.sendMessage(
        senderId: patId,
        message: 'Hello',
        roomId: 'CHAT_${patId}_$docId',
        type: 'patient',
        receiverId: docId,
      );
      final readOk = await api.markChatRoomRead(roomId: 'CHAT_${patId}_$docId');

      expect(capturedRequests.length, equals(4));
      for (final r in capturedRequests) {
        expect(r.headers['apikey']?.isNotEmpty, isTrue, reason: 'Missing apikey on ${r.url}');
      }
      expect(msgRes['success'], isFalse);
      expect(msgRes['statusCode'], equals(403));
      expect(msgRes['message'], equals('Access Denied'));
      expect(sendRes['success'], isTrue);
      expect(readOk, isTrue);
    });

    testWidgets(
      '2. WhatsAppChatModal loads history, shows error+Retry on failure, sends without duplicates, and deduplicates server messages',
      (tester) async {
        int fetchCalls = 0;
        final serverMsgs = <Map<String, dynamic>>[
          {
            'id': 'msg-1',
            'room_id': 'CHAT_${patId}_$docId',
            'sender_id': docId,
            'message': 'Welcome! How are you feeling?',
            'type': 'doctor',
            'read': false,
            'created_at': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String(),
          },
          // Duplicate ID to verify deduplication
          {
            'id': 'msg-1',
            'room_id': 'CHAT_${patId}_$docId',
            'sender_id': docId,
            'message': 'Welcome! How are you feeling?',
            'type': 'doctor',
            'read': false,
            'created_at': DateTime.now().subtract(const Duration(minutes: 5)).toIso8601String(),
          },
        ];

        ApiService.debugHttpClient = MockClient((req) async {
          if (req.url.path.contains('/chat/messages')) {
            fetchCalls++;
            if (fetchCalls == 1) {
              return http.Response(
                jsonEncode({'success': false, 'message': 'Access Denied'}),
                403,
              );
            }
            return http.Response(
              jsonEncode({'success': true, 'messages': serverMsgs}),
              200,
            );
          }
          if (req.url.path.contains('/chat/send')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final newMsg = {
              'id': 'msg-2',
              'room_id': 'CHAT_${patId}_$docId',
              'sender_id': patId,
              'message': body['message'],
              'type': 'patient',
              'read': false,
              'created_at': DateTime.now().toIso8601String(),
            };
            serverMsgs.add(newMsg);
            return http.Response(
              jsonEncode({'success': true, 'chat': newMsg}),
              201,
            );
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
                  currentUserRole: 'Patient',
                  patientId: patId,
                  doctorId: docId,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // First call failed -> shows error banner + Retry (not misleading empty state)
        expect(find.byKey(const Key('whatsapp_chat_error_banner')), findsOneWidget);
        expect(find.byKey(const Key('whatsapp_chat_retry_btn')), findsOneWidget);
        expect(find.text('Access Denied'), findsOneWidget);

        // Retry succeeds and deduplicates msg-1
        await tester.tap(find.byKey(const Key('whatsapp_chat_retry_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('whatsapp_chat_error_banner')), findsNothing);
        expect(find.text('Welcome! How are you feeling?'), findsOneWidget);

        // Send a message -> appears once (no optimistic duplicate)
        await tester.enterText(find.byType(TextField), 'I am feeling better today');
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('I am feeling better today'), findsOneWidget);
      },
    );

    testWidgets(
      '3. Upcoming Visits hides past/completed/cancelled visits, moves past active visits to Previous, and cancels eligible future visit with exact dialog',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = PatientProblemService();
        service.currentPatient = PatientProfile(
          id: patId,
          name: 'Anu Reddy',
          phone: '9876543210',
          city: 'Hyderabad',
          gender: 'Female',
          age: '29',
        );
        await SessionService().saveSession(
          userId: patId,
          email: 'anu@example.com',
          name: 'Anu Reddy',
          phone: '9876543210',
          role: 'Patient',
          token: 'test-token',
        );

        final tomorrowStr = DateTime.now().add(const Duration(days: 1)).toIso8601String().split('T').first;
        final yesterdayStr = DateTime.now().subtract(const Duration(days: 2)).toIso8601String().split('T').first;

        String futureStatus = 'CONFIRMED';
        bool cancelCalled = false;

        List<Map<String, dynamic>> buildAppointments() => [
              {
                'id': 'visit-future-1',
                'patient_id': patId,
                'patient_name': 'Anu Reddy',
                'dentist_id': docId,
                'dentist_name': 'Dr. Future',
                'clinic_name': 'Raghu Hospital',
                'treatment': 'Online Consultation',
                'appointment_date': tomorrowStr,
                'date': tomorrowStr,
                'time_slot': '11:30 AM',
                'status': futureStatus,
              },
              {
                'id': 'visit-past-pending',
                'patient_id': patId,
                'patient_name': 'Anu Reddy',
                'dentist_id': docId,
                'dentist_name': 'Dr. PastPending',
                'clinic_name': 'Raghu Hospital',
                'treatment': 'Follow-up',
                'appointment_date': yesterdayStr,
                'date': yesterdayStr,
                'time_slot': '09:00 AM',
                'status': 'PENDING',
              },
              {
                'id': 'visit-completed',
                'patient_id': patId,
                'patient_name': 'Anu Reddy',
                'dentist_id': docId,
                'dentist_name': 'Dr. Done',
                'clinic_name': 'Raghu Hospital',
                'treatment': 'Routine Checkup',
                'appointment_date': yesterdayStr,
                'date': yesterdayStr,
                'time_slot': '10:00 AM',
                'status': 'COMPLETED',
              },
            ];

        for (final raw in buildAppointments()) {
          service.addTestRequest(
            PatientConsultationRequest(
              id: raw['id'] as String,
              patientId: patId,
              patientName: 'Anu Reddy',
              patientPhone: '9876543210',
              problemCategory: raw['treatment'] as String,
              problemDescription: '',
              severity: 'Mild',
              submittedAt: DateTime.now(),
              confirmedDate: raw['appointment_date'] as String,
              confirmedTimeSlot: raw['time_slot'] as String,
              status: raw['status'] as String,
              assignedDoctorId: docId,
              assignedDoctorName: raw['dentist_name'] as String,
              assignedDoctorClinic: 'Raghu Hospital',
            ),
          );
        }

        ApiService.debugHttpClient = MockClient((req) async {
          if (req.url.path.contains('/appointments/visit-future-1/cancel')) {
            cancelCalled = true;
            futureStatus = 'CANCELLED';
            return http.Response(
              jsonEncode({'success': true, 'message': 'Appointment cancelled successfully.'}),
              200,
            );
          }
          if (req.method == 'GET' && req.url.path.contains('/appointments')) {
            return http.Response(
              jsonEncode({'success': true, 'appointments': buildAppointments()}),
              200,
            );
          }
          return http.Response(jsonEncode({'success': true, 'data': [], 'requests': []}), 200);
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: PatientDashboardScreen(initialTabIndex: 2),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        // Open Upcoming Visits sub-tab
        await tester.tap(find.byKey(const Key('visits_tab_upcoming')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // ONLY future confirmed visit appears in Upcoming Visits
        expect(find.byKey(const Key('visit_card_visit-future-1')), findsOneWidget);
        expect(find.byKey(const Key('visit_card_visit-past-pending')), findsNothing);
        expect(find.byKey(const Key('visit_card_visit-completed')), findsNothing);

        // Cancel Visit dialog -> Cancel keeps it; Confirm cancels and removes from Upcoming
        final cancelBtn = find.byKey(const Key('cancel_visit_button_visit-future-1'));
        await tester.ensureVisible(cancelBtn);
        await tester.pump();
        await tester.tap(cancelBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('Are you sure you want to cancel this visit?'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(cancelCalled, isFalse);

        await tester.tap(cancelBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('confirm_cancel_visit_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(cancelCalled, isTrue);
        expect(find.byKey(const Key('visit_card_visit-future-1')), findsNothing);

        // Open Previous Visits -> BOTH past pending AND completed appear here
        final prevTab = find.byKey(const Key('visits_tab_previous'));
        await tester.ensureVisible(prevTab);
        await tester.pump();
        await tester.tap(prevTab);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('visit_card_visit-past-pending')), findsOneWidget);
        expect(find.byKey(const Key('visit_card_visit-completed')), findsOneWidget);
        expect(find.byKey(const Key('cancel_visit_button_visit-past-pending')), findsNothing);
      },
    );
  });
}
