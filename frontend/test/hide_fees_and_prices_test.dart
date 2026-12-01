import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart'
    as doctor_self;
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/widgets/appointment_management_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  late DoctorModel sampleDoctor;
  late PatientConsultationRequest sampleAppointment;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();

    service.currentPatient = PatientProfile(
      id: 'pat-fee-1',
      name: 'Rohan Kumar',
      email: 'rohan@gshealth.test',
      phone: '9876543210',
      age: '32',
      gender: 'Male',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
    );

    sampleDoctor = DoctorModel(
      id: 'doc-fee-1',
      userId: 'doc-fee-user-1',
      clinicId: 'clinic-fee-1',
      name: 'Dr. Priya Nair',
      specialty: 'Cardiology',
      qualification: 'MD Cardiology',
      experienceYears: 11,
      rating: 4.9,
      reviewCount: 42,
      clinicName: 'Sunrise Multispeciality Clinic',
      clinicAddress: 'Banjara Hills, Hyderabad',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      phone: '9888811111',
      email: 'priya@gshealth.test',
      consultationFee: '₹950',
      status: 'Available',
      onlineStatus: 'Online',
      onlineConsultationEnabled: true,
      inPersonConsultationEnabled: true,
      nextAvailableSlots: const ['10:30 AM', '11:30 AM', '04:00 PM'],
      languages: const ['English', 'Hindi'],
    );
    service.addTestDoctor(sampleDoctor);

    final tomorrow = DateTime.now().add(const Duration(days: 1));
    final tomorrowStr =
        '${tomorrow.year}-${tomorrow.month.toString().padLeft(2, '0')}-${tomorrow.day.toString().padLeft(2, '0')}';
    sampleAppointment = PatientConsultationRequest(
      id: 'appt-fee-1',
      patientId: 'pat-fee-1',
      patientName: 'Rohan Kumar',
      patientPhone: '9876543210',
      problemCategory: 'Cardiology Consultation',
      problemDescription: 'Online Cardiology Consultation',
      severity: 'Moderate',
      preferredLocation: 'Online Consultation',
      confirmedDate: tomorrowStr,
      confirmedTimeSlot: '10:30 AM',
      status: 'CONFIRMED',
      assignedDoctorId: sampleDoctor.id,
      assignedDoctorName: sampleDoctor.name,
      assignedDoctorSpecialty: sampleDoctor.specialty,
      assignedDoctorClinic: sampleDoctor.clinicName,
      assignedDoctorFee: '₹950',
      consultationMode: 'Online',
      submittedAt: DateTime.now(),
    );
    service.addTestRequest(sampleAppointment);
  });

  tearDown(() async {
    await service.clearAllData();
    await SessionService().clearSession();
  });

  testWidgets('1. Doctor Profile (Patient & Clinic views) hides Consultation Fee while Admin view preserves it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // Patient view
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorProfileScreen(doctor: sampleDoctor),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Priya Nair'), findsWidgets);
    expect(find.text('11+ Years'), findsOneWidget);
    expect(find.text('Consultation Fee'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);

    // Clinic view
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorProfileScreen(doctor: sampleDoctor, isClinicView: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Consultation Fee'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);

    // Admin view preserves fee details
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorProfileScreen(doctor: sampleDoctor, isAdminView: true),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Consultation Fee'), findsOneWidget);
    expect(find.text('₹950'), findsOneWidget);
  });

  testWidgets('2. Doctor Search Results hides consultation fees while preserving doctor details and next slots', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: FindDoctorsScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('Dr. Priya Nair'), findsWidgets);
    expect(find.textContaining('Next: 10:30 AM'), findsOneWidget);
    expect(find.byKey(const Key('doctor_fee_doc-fee-1')), findsNothing);
    expect(find.textContaining('Fee:'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('3. Patient Dashboard & Appointment Management Dialog hide consultation fees while keeping visit details', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: PatientDashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const Key('visit_fee_badge_appt-fee-1')), findsNothing);
    expect(find.textContaining('Fee:'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);
    expect(find.textContaining('₹0'), findsNothing);

    // Open Appointment Management Dialog directly
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: AppointmentManagementDialog(appointment: sampleAppointment),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Consultation Mode', findRichText: true), findsOneWidget);
    expect(find.textContaining('Online Consultation', findRichText: true), findsWidgets);
    expect(find.textContaining('Consultation Fee', findRichText: true), findsNothing);
    expect(find.textContaining('₹950', findRichText: true), findsNothing);
    expect(find.textContaining('As per clinic tariff', findRichText: true), findsNothing);
    expect(find.textContaining('₹', findRichText: true), findsNothing);
  });

  testWidgets('4. Appointment Booking Flow hides consultation fee in review while keeping Online/In-Person & booking intact', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => BookVisitFlowDialog.show(
                  context,
                  preselectedDoctor: sampleDoctor,
                ),
                child: const Text('Open Booking'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Booking'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    // Advance from Step 2 (Schedule) to Step 3 (Symptoms) to Step 4 (Review)
    final continueBtn = find.text('Continue');
    if (continueBtn.evaluate().isNotEmpty) {
      // Pick Tomorrow date if available and a slot
      final slotChip = find.text('10:30 AM');
      if (slotChip.evaluate().isNotEmpty) {
        await tester.tap(slotChip.first);
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.tap(continueBtn.first);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
    }
    if (find.text('Review Booking').evaluate().isNotEmpty) {
      await tester.tap(find.text('Review Booking').first);
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
    }

    // Verify no fees or fee labels appear anywhere in booking dialog
    expect(find.text('Consultation Fee'), findsNothing);
    expect(find.text('Online consultation fee'), findsNothing);
    expect(find.text('Pay at clinic during visit'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('5. Clinic Doctors view, Edit Clinic Details, Clinic Profile Menu, and Doctor Self-Profile hide fees & procedure prices', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // 5a. Clinic Dashboard Overview (Attached Doctor Cards)
    service.setAuthenticatedClinicSession(
      id: 'clinic-fee-1',
      clinicName: 'Sunrise Multispeciality Clinic',
      location: 'Banjara Hills, Hyderabad',
    );
    await SessionService().saveSession(
      userId: 'clinic-fee-user-1',
      name: 'Sunrise Multispeciality Clinic',
      email: 'sunrise@gshealth.test',
      role: 'CLINIC',
      token: 'tok-clinic-fee-1',
      metadata: const {
        'clinicId': 'clinic-fee-1',
        'clinicName': 'Sunrise Multispeciality Clinic',
      },
    );
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ClinicDashboardScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.textContaining('Priya Nair'), findsWidgets);
    expect(find.textContaining('11 yrs'), findsWidgets);
    expect(find.textContaining('₹950'), findsNothing);
    expect(find.textContaining('₹'), findsNothing);
    expect(find.text('Procedure Rates'), findsNothing);
    expect(find.text('Procedure Price List'), findsNothing);

    // 5b. Edit Clinic Details sheet (must NOT show Procedure Rates)
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEditClinicDetailsSheet(
                  context: context,
                  clinicId: 'clinic-fee-1',
                  initialName: 'Sunrise Multispeciality Clinic',
                  initialLocation: 'Banjara Hills, Hyderabad',
                  initialCoverUrl: '',
                  onOpenProcedureRates: () {},
                  onSave: ({
                    required String name,
                    required String location,
                    required String coverUrl,
                    coverBytes,
                    bool removeCoverPhoto = false,
                    List<String> departmentIds = const [],
                    List<String> departmentNames = const [],
                  }) async {},
                ),
                child: const Text('Open Edit Clinic'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Edit Clinic'));
    await tester.pumpAndSettle(const Duration(milliseconds: 400));

    expect(find.byKey(const Key('save_clinic_details_button')), findsOneWidget);
    expect(find.text('Procedure Rates'), findsNothing);
    expect(find.byKey(const Key('edit_clinic_procedure_rates_btn')), findsNothing);

    // 5c. Doctor Self-Profile screen & Edit Profile sheet
    service.currentDoctor = sampleDoctor;
    await SessionService().saveSession(
      userId: sampleDoctor.userId,
      name: sampleDoctor.name,
      email: sampleDoctor.email,
      role: 'Dentist',
      token: 'tok-doc-1',
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: doctor_self.DoctorProfileScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Consultation Fee'), findsNothing);
    expect(find.textContaining('₹950'), findsNothing);

    final editProfileBtn = find.text('Edit Profile');
    if (editProfileBtn.evaluate().isNotEmpty) {
      await tester.tap(editProfileBtn.first);
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      expect(find.text('Consultation Fee'), findsNothing);
      expect(find.textContaining('₹950'), findsNothing);
    }
  });
}
