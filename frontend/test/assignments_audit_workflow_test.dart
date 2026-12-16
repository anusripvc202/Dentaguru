import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_assignment_timeline_dialog.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_patient_assignment_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugHttpClient = null;
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    PatientProblemService().setDentistMode(false);
    await SessionService().clearSession();
  });

  group('Assignments & Audit UI – Current vs History, Filters, Eligibility & Modals', () {
    PatientProblemService buildSeededService() {
      final service = PatientProblemService();
      service.setDoctorsForTesting([
        DoctorModel(
          id: 'doc-a',
          name: 'Dr. Doctor A',
          specialty: 'Cardiology',
          qualification: 'MD',
          experienceYears: 8,
          rating: 4.8,
          reviewCount: 15,
          clinicName: 'Care Dental & Health Clinic',
          phone: '9000000001',
          email: 'doca@test.com',
          status: 'Available',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const ['10:00 AM'],
          consultationFee: '₹500',
        ),
        DoctorModel(
          id: 'doc-b',
          name: 'Dr. Doctor B',
          specialty: 'Neurology',
          qualification: 'DM',
          experienceYears: 10,
          rating: 4.9,
          reviewCount: 22,
          clinicName: 'Metro Specialty Hospital',
          phone: '9000000002',
          email: 'docb@test.com',
          status: 'Available',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const ['11:30 AM'],
          consultationFee: '₹700',
        ),
        DoctorModel(
          id: 'doc-unavail',
          name: 'Dr. Unavailable Spec',
          specialty: 'Orthopedics',
          qualification: 'MS',
          experienceYears: 7,
          rating: 4.6,
          reviewCount: 8,
          clinicName: 'Metro Specialty Hospital',
          phone: '9000000003',
          email: 'docu@test.com',
          status: 'Unavailable',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const [],
          consultationFee: '₹600',
        ),
        DoctorModel(
          id: 'doc-pending',
          name: 'Dr. Pending Review',
          specialty: 'Dental',
          qualification: 'BDS',
          experienceYears: 2,
          rating: 4.0,
          reviewCount: 1,
          clinicName: 'Pending Clinic',
          phone: '9000000004',
          email: 'docp@test.com',
          status: 'Available',
          verificationStatus: 'PENDING_VERIFICATION',
          nextAvailableSlots: const [],
          consultationFee: '₹300',
        ),
      ]);

      service.setTestAssignmentHistory([
        // Ravi Case: initial assignment to Doctor A, later reassigned to Doctor B
        {
          'id': 'hist-ravi-1',
          'patient_id': 'pat-ravi',
          'patient_name': 'Ravi Kumar',
          'patient_phone': '+919876543210',
          'doctor_id': 'doc-a',
          'doctor_name': 'Dr. Doctor A',
          'doctor_specialty': 'Cardiology',
          'clinic_name': 'Care Dental & Health Clinic',
          'district_name': 'Hyderabad',
          'assignment_source': 'MAIN_ADMIN_ASSIGNMENT',
          'assigned_by_name': 'Main Admin',
          'assignment_reason': 'Initial specialist match',
          'status': 'ASSIGNED',
          'request_id': 'req-ravi',
          'request_status': 'DENTIST_ASSIGNED',
          'problem_category': 'Chest Pain Consultation',
          'created_at': '2026-12-15T09:00:00Z',
        },
        {
          'id': 'hist-ravi-2',
          'previous_assignment_id': 'hist-ravi-1',
          'patient_id': 'pat-ravi',
          'patient_name': 'Ravi Kumar',
          'patient_phone': '+919876543210',
          'doctor_id': 'doc-b',
          'doctor_name': 'Dr. Doctor B',
          'doctor_specialty': 'Neurology',
          'clinic_name': 'Metro Specialty Hospital',
          'previous_doctor_name': 'Dr. Doctor A',
          'district_name': 'Hyderabad',
          'assignment_source': 'MAIN_ADMIN_ASSIGNMENT',
          'assigned_by_name': 'Main Admin',
          'assignment_reason': 'Doctor A unavailable; reassigned to Dr. Doctor B',
          'status': 'REASSIGNED',
          'request_id': 'req-ravi',
          'request_status': 'DENTIST_ASSIGNED',
          'problem_category': 'Chest Pain Consultation',
          'created_at': '2026-12-15T10:30:00Z',
        },
        // Completed case (locked / read-only)
        {
          'id': 'hist-sita-1',
          'patient_id': 'pat-sita',
          'patient_name': 'Sita Devi',
          'patient_phone': '+919876543211',
          'doctor_id': 'doc-a',
          'doctor_name': 'Dr. Doctor A',
          'doctor_specialty': 'Cardiology',
          'clinic_name': 'Care Dental & Health Clinic',
          'district_name': 'Warangal',
          'assignment_source': 'SUB_ADMIN_ASSIGNMENT',
          'assigned_by_name': 'Warangal Coordinator',
          'assignment_reason': 'Completed visit',
          'status': 'ASSIGNED',
          'request_id': 'req-sita',
          'request_status': 'COMPLETED',
          'problem_category': 'Follow-up Care',
          'created_at': '2026-12-14T11:00:00Z',
        },
      ]);

      return service;
    }

    testWidgets(
      'Separates Current Assignments (latest only) from Assignment History (all Before -> After events) and gates Reassign cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = buildSeededService();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: GsHealthPatientAssignmentPanel(
                  problemService: service,
                  onRefresh: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Header & 4 KPI cards
        expect(find.text('Doctor Assignments & Change History'), findsOneWidget);
        expect(find.text('Total Assignments'), findsOneWidget);
        expect(find.text('Current Assignments'), findsWidgets);
        expect(find.text('Reassigned Cases'), findsOneWidget);
        expect(find.text('Direct Patient Bookings'), findsOneWidget);

        // Current Assignments tab shows ONLY 1 card for Ravi (Doctor B current) + 1 card for Sita (Completed)
        expect(find.text('Ravi Kumar'), findsOneWidget);
        expect(find.text('+919876543210'), findsOneWidget);
        expect(find.text('Dr. Doctor B'), findsOneWidget);
        expect(
          find.textContaining('Previously Dr. Doctor A → Dr. Doctor B'),
          findsOneWidget,
        );
        // Completed Sita record is read-only; only Ravi's open request shows Reassign Doctor
        expect(find.text('Read-only History (Completed)'), findsOneWidget);
        expect(find.text('Reassign Doctor'), findsOneWidget);

        // Switch to Assignment History tab: all 3 audit events are preserved
        await tester.tap(find.text('Assignment History').first);
        await tester.pumpAndSettle();

        expect(find.text('Superseded (Read-only)'), findsOneWidget);
        expect(find.text('Reassigned (Current)'), findsOneWidget);
        expect(find.text('View Patient Timeline'), findsNWidgets(3));

        // Open Reassign Doctor modal from Current Assignments and confirm unavailable warning + unapproved doctor exclusion
        await tester.tap(find.text('Current Assignments').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Reassign Doctor'));
        await tester.pumpAndSettle();

        expect(find.text('Patient: Ravi Kumar'), findsOneWidget);
        // Open doctor dropdown: Pending Review must be excluded; Unavailable must be tagged
        final docDropdown = find.byType(DropdownButtonFormField<DoctorModel>);
        await tester.ensureVisible(docDropdown);
        await tester.pumpAndSettle();
        await tester.tap(docDropdown);
        await tester.pumpAndSettle();
        expect(find.textContaining('Dr. Pending Review'), findsNothing);
        expect(find.textContaining('Dr. Unavailable Spec'), findsWidgets);
        expect(find.textContaining('[Unavailable]'), findsWidgets);

        await tester.tap(find.textContaining('Dr. Unavailable Spec').last);
        await tester.pumpAndSettle();

        expect(
          find.text('Selected doctor is currently marked Unavailable/Busy.'),
          findsOneWidget,
        );
        // Confirm button stays disabled until unavailable confirmation checkbox is ticked
        final confirmBtnDisabled = tester.widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Confirm Reassignment'),
        );
        expect(confirmBtnDisabled.onPressed, isNull);
      },
    );

    testWidgets(
      'Renders cleanly on narrow 360px mobile viewport without RenderFlex overflow and filters + Clear Filters work',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final service = buildSeededService();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: GsHealthPatientAssignmentPanel(
                  problemService: service,
                  onRefresh: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);

        // Search patient by mobile phone
        await tester.enterText(
          find.widgetWithText(TextField, 'Search patient name or mobile...'),
          '9876543211',
        );
        await tester.pumpAndSettle();
        expect(find.text('Sita Devi'), findsOneWidget);
        expect(find.text('Ravi Kumar'), findsNothing);

        // Clear Filters restores Ravi
        final clearBtn = find.text('Clear Filters').first;
        await tester.ensureVisible(clearBtn);
        await tester.pumpAndSettle();
        await tester.tap(clearBtn);
        await tester.pumpAndSettle();
        expect(find.text('Ravi Kumar'), findsOneWidget);
      },
    );

    testWidgets(
      'GsHealthAssignmentTimelineDialog displays chronological 1..N Before -> After steps and Latest Assignment badge',
      (tester) async {
        ApiService.debugHttpClient = MockClient((request) async {
          if (request.url.path.contains('/patient-assignments/patient/pat-ravi')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'patientId': 'pat-ravi',
                'timeline': [
                  {
                    'id': 'h1',
                    'doctor_name': 'Dr. Doctor A',
                    'doctor_specialty': 'Cardiology',
                    'clinic_name': 'Care Dental & Health Clinic',
                    'assignment_source': 'MAIN_ADMIN_ASSIGNMENT',
                    'assigned_by_name': 'Main Admin',
                    'assignment_reason': 'Initial specialist match',
                    'district_name': 'Hyderabad',
                    'problem_category': 'Chest Pain Consultation',
                    'created_at': '2026-12-15T09:00:00Z',
                  },
                  {
                    'id': 'h2',
                    'previous_doctor_name': 'Dr. Doctor A',
                    'doctor_name': 'Dr. Doctor B',
                    'doctor_specialty': 'Neurology',
                    'clinic_name': 'Metro Specialty Hospital',
                    'assignment_source': 'MAIN_ADMIN_ASSIGNMENT',
                    'assigned_by_name': 'Main Admin',
                    'assignment_reason': 'Patient requested Doctor B',
                    'district_name': 'Hyderabad',
                    'problem_category': 'Chest Pain Consultation',
                    'created_at': '2026-12-15T10:30:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: GsHealthAssignmentTimelineDialog(
                patientId: 'pat-ravi',
                patientName: 'Ravi Kumar',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Patient Assignment Timeline'), findsOneWidget);
        expect(find.text('Superseded (Read-only)'), findsOneWidget);
        expect(find.text('Latest Assignment'), findsOneWidget);
        expect(find.text('Dr. Doctor A → Dr. Doctor B'), findsOneWidget);
        expect(find.textContaining('Metro Specialty Hospital'), findsOneWidget);
      },
    );
  });

  group('Doctor & Patient Mobile App Live Sync on Reassignment', () {
    test(
      'Doctor A queue drops reassigned request immediately when backend returns empty/new list, and Doctor B receives it; Patient updates from Doctor A to Doctor B',
      () async {
        const reqUuid = '11111111-1111-4111-8111-111111111111';
        const raviId = '22222222-2222-4222-8222-222222222222';
        const docAId = '33333333-3333-4333-8333-333333333333';
        const docBId = '44444444-4444-4444-8444-444444444444';

        final service = PatientProblemService();
        service.setDentistMode(true);
        service.setDoctorsForTesting([
          DoctorModel(
            id: docAId,
            userId: docAId,
            name: 'Dr. Doctor A',
            specialty: 'Cardiology',
            qualification: 'MD',
            experienceYears: 8,
            rating: 4.8,
            reviewCount: 10,
            clinicName: 'Care Clinic',
            phone: '9000000001',
            email: 'doca@test.com',
            status: 'Available',
            verificationStatus: 'APPROVED',
            nextAvailableSlots: const ['10:00 AM'],
            consultationFee: '₹500',
          ),
          DoctorModel(
            id: docBId,
            userId: docBId,
            name: 'Dr. Doctor B',
            specialty: 'Neurology',
            qualification: 'DM',
            experienceYears: 9,
            rating: 4.9,
            reviewCount: 12,
            clinicName: 'Metro Hospital',
            phone: '9000000002',
            email: 'docb@test.com',
            status: 'Available',
            verificationStatus: 'APPROVED',
            nextAvailableSlots: const ['11:00 AM'],
            consultationFee: '₹700',
          ),
        ]);
        // Phase 1: Backend returns Ravi assigned to Doctor A
        ApiService.debugHttpClient = MockClient((request) async {
          if (request.url.path.contains('/dentist/assigned-requests')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'requests': [
                  {
                    'id': reqUuid,
                    'patient_id': raviId,
                    'patientName': 'Ravi Kumar',
                    'patientPhone': '+919876543210',
                    'problem_category': 'Chest Pain',
                    'status': 'DENTIST_ASSIGNED',
                    'suggested_dentist_id': docAId,
                    'assigned_doctor_id': docAId,
                    'assigned_doctor_name': 'Dr. Doctor A',
                    'created_at': '2026-12-15T09:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });
        service.currentDoctor = service.allDoctors.first;

        await service.syncProblemRequestsFromApi();
        await service.syncDentistAssignedRequestsFromApi(docAId);
        expect(service.dentistAssignedRequests.length, 1);
        expect(service.dentistAssignedRequests.first.id, reqUuid);

        // Phase 2: Main Admin reassigns Ravi to Doctor B -> Doctor A backend now returns []
        ApiService.debugHttpClient = MockClient((request) async {
          if (request.url.path.contains('/dentist/assigned-requests')) {
            return http.Response(
              jsonEncode({'success': true, 'requests': []}),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        await service.syncProblemRequestsFromApi();
        await service.syncDentistAssignedRequestsFromApi(docAId);
        expect(
          service.dentistAssignedRequests,
          isEmpty,
          reason: 'Doctor A queue must drop reassigned request even from _requests cache',
        );
        expect(
          service.requests.where((r) => r.id == reqUuid),
          isEmpty,
        );

        // Phase 3: Doctor B logs in and fetches assigned requests -> receives Ravi cleanly
        service.currentDoctor = service.allDoctors[1];
        ApiService.debugHttpClient = MockClient((request) async {
          if (request.url.path.contains('/dentist/assigned-requests')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'requests': [
                  {
                    'id': reqUuid,
                    'patient_id': raviId,
                    'patientName': 'Ravi Kumar',
                    'patientPhone': '+919876543210',
                    'problem_category': 'Chest Pain',
                    'status': 'DENTIST_ASSIGNED',
                    'suggested_dentist_id': docBId,
                    'assigned_doctor_id': docBId,
                    'assigned_doctor_name': 'Dr. Doctor B',
                    'assigned_doctor_clinic': 'Metro Hospital',
                    'created_at': '2026-12-15T09:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        await service.syncProblemRequestsFromApi();
        await service.syncDentistAssignedRequestsFromApi(docBId);
        expect(service.dentistAssignedRequests.length, 1);
        expect(service.dentistAssignedRequests.first.patientName, 'Ravi Kumar');
        expect(service.dentistAssignedRequests.first.assignedDoctorId, docBId);

        // Phase 4: Patient Ravi refreshes problem requests -> updates from Doctor A to Doctor B cleanly
        service.setDentistMode(false);
        service.currentPatient = PatientProfile(
          id: raviId,
          name: 'Ravi Kumar',
          phone: '+919876543210',
        );
        ApiService.debugHttpClient = MockClient((request) async {
          if (request.url.path.contains('/patient/problem-requests')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'requests': [
                  {
                    'id': reqUuid,
                    'patient_id': raviId,
                    'patientName': 'Ravi Kumar',
                    'patientPhone': '+919876543210',
                    'problem_category': 'Chest Pain',
                    'status': 'DENTIST_ASSIGNED',
                    'suggested_dentist_id': docBId,
                    'assigned_doctor_name': 'Dr. Doctor B',
                    'assigned_doctor_specialty': 'Neurology',
                    'assigned_doctor_clinic': 'Metro Hospital',
                    'created_at': '2026-12-15T09:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        });

        await service.syncProblemRequestsFromApi();
        final raviReq = service.requests.firstWhere((r) => r.id == reqUuid);
        expect(raviReq.assignedDoctorId, docBId);
        expect(raviReq.assignedDoctorName, 'Dr. Doctor B');
        expect(raviReq.assignedDoctorClinic, 'Metro Hospital');
      },
    );
  });
}
