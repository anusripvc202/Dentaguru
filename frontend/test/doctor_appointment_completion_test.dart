import 'dart:async';

import 'package:dentaguru/core/constants/booking_rules_config.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_patient_directory_panel.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_patient_tracking_tabs.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  DoctorModel makeDoctor() => DoctorModel(
        id: 'doc-comp-1',
        userId: 'doc-u-comp-1',
        name: 'Dr. Kavitha Rao',
        specialty: 'Cardiology',
        qualification: 'MD Cardiology',
        experienceYears: 12,
        rating: 4.9,
        reviewCount: 30,
        clinicName: 'GS Heart Clinic',
        clinicAddress: 'Banjara Hills, Hyderabad',
        phone: '9888811111',
        email: 'kavitha@gshealth.test',
        status: 'Available',
        verificationStatus: 'APPROVED',
        nextAvailableSlots: const ['10:00 AM', '11:00 AM'],
        consultationFee: '₹700',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500034',
      );

  String todayYmd() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  PatientConsultationRequest makeAppointment({
    required String id,
    required String patientName,
    required String status,
    int delayMinutes = 0,
  }) {
    return PatientConsultationRequest(
      id: id,
      patientId: 'pat-u-1',
      patientName: patientName,
      patientPhone: '9876543210',
      problemCategory: 'Cardiology',
      problemDescription: 'Chest tightness review',
      severity: 'Moderate',
      status: status,
      delayMinutes: delayMinutes,
      submittedAt: DateTime.now(),
      assignedDoctorId: 'doc-comp-1',
      assignedDoctorName: 'Dr. Kavitha Rao',
      consultationMode: 'In-Person',
      confirmedDate: todayYmd(),
      confirmedTimeSlot: '10:00 AM',
      scheduledEndTime: '10:30 AM',
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (MethodCall call) async => null);
    BookingRulesConfig.debugNowOverride = null;
    ApiService.debugCompleteConsultationOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugCompleteConsultationOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  testWidgets('1. Mark as Completed appears ONLY on CONFIRMED, ACCEPTED, IN_PROGRESS, and DELAYED appointments (never PENDING/COMPLETED/CANCELLED/REJECTED)', (tester) async {
    tester.view.physicalSize = const Size(500, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final doc = makeDoctor();
    final service = PatientProblemService();
    service.addTestDoctor(doc);
    service.currentDoctor = doc;

    service.addTestRequest(makeAppointment(id: 'appt-conf', patientName: 'Pat Conf', status: 'CONFIRMED'));
    service.addTestRequest(makeAppointment(id: 'appt-acc', patientName: 'Pat Acc', status: 'ACCEPTED'));

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-conf')), findsOneWidget);
    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-acc')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await service.clearAllData();
    service.addTestDoctor(doc);
    service.currentDoctor = doc;

    service.addTestRequest(makeAppointment(id: 'appt-prog', patientName: 'Pat Prog', status: 'IN_PROGRESS'));
    service.addTestRequest(makeAppointment(id: 'appt-del', patientName: 'Pat Del', status: 'DELAYED', delayMinutes: 15));

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-prog')), findsOneWidget);
    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-del')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await service.clearAllData();
    service.addTestDoctor(doc);
    service.currentDoctor = doc;

    service.addTestRequest(makeAppointment(id: 'appt-pend', patientName: 'Pat Pend', status: 'PENDING'));
    service.addTestRequest(makeAppointment(id: 'appt-comp', patientName: 'Pat Comp', status: 'COMPLETED'));

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-pend')), findsNothing);
    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-comp')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await service.clearAllData();
    service.addTestDoctor(doc);
    service.currentDoctor = doc;

    service.addTestRequest(makeAppointment(id: 'appt-canc', patientName: 'Pat Canc', status: 'CANCELLED'));
    service.addTestRequest(makeAppointment(id: 'appt-rej', patientName: 'Pat Rej', status: 'REJECTED'));

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-canc')), findsNothing);
    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-rej')), findsNothing);
  });

  testWidgets('2. Confirmation dialog, loading/duplicate prevention, COMPLETED badge update, and failure state preservation', (tester) async {
    tester.view.physicalSize = const Size(450, 950);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final doc = makeDoctor();
    final service = PatientProblemService();
    service.addTestDoctor(doc);
    service.currentDoctor = doc;

    service.addTestRequest(makeAppointment(id: 'appt-flow-1', patientName: 'Ravi Kumar', status: 'CONFIRMED'));

    int apiCalls = 0;
    Completer<Map<String, dynamic>>? pendingCompleter;
    ApiService.debugCompleteConsultationOverride = ({required String appointmentId}) {
      apiCalls++;
      return pendingCompleter!.future;
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: DentistTimelineScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final completeBtn = find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-flow-1'));
    await tester.ensureVisible(completeBtn);
    await tester.tap(completeBtn);
    await tester.pump(const Duration(milliseconds: 300));

    // Confirmation dialog with exact prompt
    expect(find.text('Are you sure you want to mark this consultation as completed?'), findsOneWidget);

    // Dismiss dialog -> no API call & state remains CONFIRMED
    await tester.tap(find.byKey(const Key('cancel_complete_appt_dialog_appt-flow-1')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(apiCalls, equals(0));
    expect(service.requests.firstWhere((r) => r.id == 'appt-flow-1').status, equals('CONFIRMED'));

    // Re-open & confirm with backend failure -> state stays CONFIRMED and error message shown
    pendingCompleter = Completer<Map<String, dynamic>>();
    await tester.ensureVisible(completeBtn);
    await tester.tap(completeBtn);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('confirm_complete_appt_dialog_appt-flow-1')));
    await tester.pump(const Duration(milliseconds: 100));
    pendingCompleter.complete({
      'success': false,
      'code': 'APPOINTMENT_FINALIZED',
      'message': 'Cannot mark consultation completed because appointment is already CANCELLED.',
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(apiCalls, equals(1));
    expect(service.requests.firstWhere((r) => r.id == 'appt-flow-1').status, equals('CONFIRMED'));
    expect(find.textContaining('Cannot mark consultation completed'), findsOneWidget);

    // Clear snackbar before retrying with loading + success
    ScaffoldMessenger.of(tester.element(find.byType(DentistTimelineScreen))).hideCurrentSnackBar();
    await tester.pump(const Duration(milliseconds: 200));

    pendingCompleter = Completer<Map<String, dynamic>>();
    await tester.ensureVisible(completeBtn);
    await tester.tap(completeBtn);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('confirm_complete_appt_dialog_appt-flow-1')));
    await tester.pump(const Duration(milliseconds: 100));

    // Loading state visible while in-flight & button disabled (blocks duplicate submissions)
    expect(find.text('Completing...'), findsOneWidget);
    await tester.tap(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-flow-1')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(apiCalls, equals(2));

    pendingCompleter.complete({
      'success': true,
      'message': 'Consultation completed and medical record generated successfully.',
      'appointment': {
        'id': 'appt-flow-1',
        'status': 'COMPLETED',
        'actual_end_at': '2026-12-16T06:00:00.000Z',
      },
    });
    await tester.pump(const Duration(milliseconds: 300));

    expect(service.requests.firstWhere((r) => r.id == 'appt-flow-1').status, equals('COMPLETED'));
    expect(find.byKey(const Key('doctor_mark_completed_appointment_btn_appt-flow-1')), findsNothing);
    expect(find.text('Completed'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Admin Patients Directory displays Completed badge and Track renders completed consultation history', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final completedPatient = PatientProfile(
      id: 'pat-dir-comp-1',
      name: 'Ravi Completed',
      phone: '9876500001',
      email: 'ravi@gshealth.test',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      trackingStatus: 'Completed',
      assignedDoctorId: 'doc-comp-1',
      assignedDoctorName: 'Dr. Kavitha Rao',
      latestAppointmentStatus: 'COMPLETED',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: AdminPatientDirectoryPanel(
                  patients: [completedPatient],
                  districts: const [],
                  doctors: const [],
                  problemService: PatientProblemService(),
                  onAddPatient: () {},
                  onOpenPatient: (_) {},
                ),
              ),
              Expanded(
                child: AdminPatientTrackingTabs.buildAppointmentsTab(const [
                  {
                    'id': 'appt-track-1',
                    'treatment': 'Cardiac Evaluation',
                    'doctorName': 'Dr. Kavitha Rao',
                    'doctorSpecialty': 'Cardiology',
                    'clinicName': 'GS Heart Clinic',
                    'date': '2026-12-16',
                    'timeSlot': '10:00 AM',
                    'consultationType': 'In-Person',
                    'status': 'COMPLETED',
                    'isCompleted': true,
                    'actualEndAt': '2026-12-16T06:00:00.000Z',
                  },
                ]),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Completed'), findsWidgets);
    expect(find.text('COMPLETED'), findsWidgets);
    expect(find.textContaining('Consultation Completed'), findsOneWidget);
    expect(find.textContaining('Dr. Kavitha Rao'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
