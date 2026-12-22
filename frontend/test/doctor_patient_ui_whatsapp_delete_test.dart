import 'dart:convert';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_patient_record_screen.dart';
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

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    await PatientProblemService().clearAllData();
  });

  group('Doctor Patient Details UI, WhatsApp Status & Appointment Delete', () {
    testWidgets(
      '1. Patient Details renders clean sections on mobile & desktop and hides internal IDs/raw API codes',
      (tester) async {
        final service = PatientProblemService();
        const uuid = '11111111-2222-4333-8444-555555555555';
        final patient = PatientProfile(
          id: uuid,
          name: 'Anu Reddy',
          phone: '9876543210',
          email: 'anu@example.com',
          age: '29',
          gender: 'Female',
          bloodGroup: 'O+',
          emergencyContact: '+91 9000011223',
          address: '42 Jubilee Hills',
          city: 'Hyderabad',
          state: 'Telangana',
          district: 'Hyderabad',
          pincode: '500033',
          languages: const ['English', 'Telugu'],
        );
        service.addTestPatient(patient);
        service.addTestRequest(
          PatientConsultationRequest(
            id: 'req_internal_123',
            patientId: uuid,
            patientName: 'Anu Reddy',
            patientPhone: '9876543210',
            problemCategory: 'Migraine',
            problemDescription: 'Recurring headache',
            symptoms: 'Headache',
            preferredLocation: 'Hyderabad',
            attachments: const [],
            severity: 'Mild',
            submittedAt: DateTime(2026, 12, 11, 10, 0),
            confirmedDate: '2026-12-11',
            confirmedTimeSlot: '10:30 AM',
            status: 'IN_PROGRESS',
            assignedDoctorName: 'Dr. Sri',
            assignedDoctorClinic: 'Raghu Hospital',
            city: 'Hyderabad',
            state: 'Telangana',
          ),
        );
        service.addMedicalRecord({
          'id': 'REC-999999',
          'patientId': uuid,
          'patientName': 'Anu Reddy',
          'type': 'prescription',
          'category': 'doctor_issued',
          'title': 'Migraine Care Plan',
          'date': '2026-12-11T09:00:00.000Z',
          'doctorName': 'Dr. Sri',
          'instructions': 'Rest and hydration',
        });

        for (final size in const [Size(360, 740), Size(1280, 820)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                key: ValueKey('patient_page_${size.width}'),
                home: DoctorPatientRecordScreen(patient: patient),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Clean sections visible
          expect(find.byKey(const Key('patient_profile_card')), findsOneWidget);
          expect(find.byKey(const Key('patient_personal_info_card')), findsOneWidget);
          expect(find.byKey(const Key('patient_contact_info_card')), findsOneWidget);
          expect(find.byKey(const Key('patient_medical_info_card')), findsOneWidget);

          // Internal codes / UUIDs hidden
          expect(find.textContaining(uuid), findsNothing);
          expect(find.textContaining('req_internal_123'), findsNothing);
          expect(find.textContaining('REC-999999'), findsNothing);

          // Check Visits tab humanizes status & date
          await tester.ensureVisible(find.byKey(const Key('tab_visits')));
          await tester.tap(find.byKey(const Key('tab_visits')));
          await tester.pumpAndSettle();
          expect(find.text('Appointment History'), findsOneWidget);
          expect(find.text('In Progress'), findsOneWidget);
          expect(find.text('IN_PROGRESS'), findsNothing);
          expect(find.textContaining('11 Dec 2026'), findsOneWidget);

          // Check Treatments tab humanizes category & date
          await tester.ensureVisible(find.byKey(const Key('tab_treatments')));
          await tester.tap(find.byKey(const Key('tab_treatments')));
          await tester.pumpAndSettle();
          expect(find.text('Medical Records'), findsOneWidget);
          expect(find.text('Prescription'), findsOneWidget);
          expect(find.text('doctor_issued'), findsNothing);
          expect(find.textContaining('11 Dec 2026'), findsOneWidget);

          expect(tester.takeException(), isNull);
        }
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
      },
    );

    testWidgets(
      '2. Accept Appointment shows honest unconfigured WhatsApp status and Delete asks exact confirmation before calling DELETE /appointments/:id',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final service = PatientProblemService();
        service.addTestDoctor(
          DoctorModel(
            id: 'doc-1',
            name: 'Dr. Sri',
            specialty: 'Neurology',
            qualification: 'MBBS, MD',
            experienceYears: 10,
            rating: 4.8,
            reviewCount: 12,
            clinicName: 'Raghu Hospital',
            email: 'sri@example.com',
            phone: '9849944530',
            status: 'Available',
            nextAvailableSlots: const ['10:30 AM'],
            consultationFee: '₹600',
          ),
        );
        service.currentDoctor = service.allDoctors.first;
        service.addTestRequest(
          PatientConsultationRequest(
            id: 'appt-test-1',
            patientId: 'pat-uuid-1',
            patientName: 'Raju',
            patientPhone: '9885522006',
            problemCategory: 'In-Person - Acne',
            problemDescription: 'Scheduled medical consultation',
            symptoms: 'Acne',
            preferredLocation: 'Hanumakonda',
            attachments: const [],
            severity: 'Mild',
            submittedAt: DateTime.now(),
            confirmedDate: DateTime.now().toIso8601String().split('T').first,
            confirmedTimeSlot: '12:30 PM',
            status: 'PENDING',
            assignedDoctorId: 'doc-1',
            assignedDoctorName: 'Dr. Sri',
            assignedDoctorClinic: 'Raghu Hospital',
            city: 'Hanumakonda',
            state: 'Telangana',
          ),
        );

        String? lastDeleteMethod;
        String? lastDeletePath;
        bool acceptCalled = false;
        String serverApptStatus = 'PENDING';
        final todayStr = DateTime.now().toIso8601String().split('T').first;

        ApiService.debugHttpClient = MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/appointments/appt-test-1/accept')) {
            acceptCalled = true;
            serverApptStatus = 'CONFIRMED';
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Appointment confirmed successfully.',
                'whatsappNotification': {
                  'success': false,
                  'providerConfigured': false,
                  'whatsappStatus': 'NotConfigured',
                  'deliveryConfirmed': false,
                  'missingEnvVars': ['WHATSAPP_API_TOKEN'],
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'DELETE' && path.endsWith('/appointments/appt-test-1')) {
            lastDeleteMethod = request.method;
            lastDeletePath = path;
            serverApptStatus = 'CANCELLED';
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Appointment cancelled successfully. Slot has been released.',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'GET' && path.contains('/appointments')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'appointments': [
                  {
                    'id': 'appt-test-1',
                    'patient_id': 'pat-uuid-1',
                    'patient_name': 'Raju',
                    'patient_phone': '9885522006',
                    'dentist_id': 'doc-1',
                    'dentist_name': 'Dr. Sri',
                    'clinic_name': 'Raghu Hospital',
                    'treatment': 'In-Person - Acne',
                    'appointment_date': todayStr,
                    'date': todayStr,
                    'time_slot': '12:30 PM',
                    'status': serverApptStatus,
                    'consultation_mode': 'In-Person',
                  }
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({'success': true, 'appointments': [], 'data': [], 'requests': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: DentistTimelineScreen(),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        // 1. Delete dialog -> Cancel does NOT call DELETE
        final deleteBtn = find.byKey(const Key('doctor_delete_appointment_btn_appt-test-1'));
        await tester.ensureVisible(deleteBtn);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(deleteBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Are you sure you want to delete this appointment?'), findsOneWidget);
        await tester.tap(find.byKey(const Key('doctor_delete_appt_cancel_appt-test-1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(lastDeleteMethod, isNull);

        // 2. Accept Appointment -> honest unconfigured WhatsApp feedback (never fake Delivered/Sent)
        final acceptBtn = find.byKey(const Key('doctor_accept_appointment_btn_appt-test-1'));
        await tester.ensureVisible(acceptBtn);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(acceptBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(acceptCalled, isTrue);
        expect(find.textContaining('WhatsApp auto-send is not configured'), findsOneWidget);
        expect(find.text('WhatsApp'), findsOneWidget);

        // 3. Delete dialog -> Confirm Delete calls DELETE /appointments/appt-test-1
        await tester.ensureVisible(deleteBtn);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(deleteBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('doctor_delete_appt_confirm_appt-test-1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(lastDeleteMethod, equals('DELETE'));
        expect(lastDeletePath?.endsWith('/appointments/appt-test-1'), isTrue);
        expect(service.requests.first.status, equals('CANCELLED'));
      },
    );
  });
}
