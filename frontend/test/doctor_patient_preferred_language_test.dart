import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_patient_record_screen.dart';
import 'package:dentaguru/features/dentist/presentation/widgets/doctor_visits_calendar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final service = PatientProblemService();
    await service.clearAllData();

    // Doctor has completely different languages (Tamil, Kannada) to verify they NEVER leak into patient fields.
    service.addTestDoctor(
      DoctorModel(
        id: 'doc_test_lang_1',
        name: 'Dr. Jai',
        specialty: 'Cardiology',
        qualification: 'MD',
        experienceYears: 10,
        rating: 4.8,
        reviewCount: 25,
        clinicName: 'Jais Clinic',
        email: '',
        phone: '+91 8985732912',
        clinicPhone: '8985732912',
        status: 'Available',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
        languages: const ['Tamil', 'Kannada'],
      ),
    );
    service.currentDoctor = service.allDoctors.first;
  });

  tearDown(() async {
    await PatientProblemService().clearAllData();
  });

  testWidgets('1 & 2 & 3. DoctorPatientRecordScreen shows Preferred Language for Telugu, English, and multiple languages', (tester) async {
    final cases = <List<String>>[
      ['Telugu'],
      ['English'],
      ['Telugu', 'Hindi', 'English'],
    ];

    for (final langs in cases) {
      final expected = langs.join(', ');
      final pat = PatientProfile(
        id: 'pat_${langs.join('_')}',
        name: 'Patient ${langs.first}',
        phone: '9000000001',
        city: 'Hyderabad',
        languages: langs,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: DoctorPatientRecordScreen(patient: pat),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Patient Preferred Language:'), findsOneWidget);
      expect(find.byKey(const Key('patient_record_preferred_language_value')), findsOneWidget);
      expect(find.text(expected), findsOneWidget);
      // Doctor languages must NEVER appear
      expect(find.textContaining('Tamil'), findsNothing);
      expect(find.textContaining('Kannada'), findsNothing);
    }
  });

  testWidgets('4. DoctorPatientRecordScreen displays "Not Provided" when patient has no language selected (no default English)', (tester) async {
    final pat = PatientProfile(
      id: 'pat_no_lang',
      name: 'Anu',
      phone: '9063663180',
      city: 'Hyderabad',
      languages: const [],
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorPatientRecordScreen(patient: pat),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Patient Preferred Language:'), findsOneWidget);
    expect(find.text('Not Provided'), findsOneWidget);
    expect(find.textContaining('English'), findsNothing);
    expect(find.textContaining('Tamil'), findsNothing);
  });

  testWidgets('5. Live update: When patient changes preferred language, DoctorPatientRecordScreen updates immediately without logout/login', (tester) async {
    final service = PatientProblemService();
    final pat = PatientProfile(
      id: 'pat_live_1',
      name: 'Surya',
      phone: '9888877777',
      city: 'Vijayawada',
      languages: const ['Telugu'],
    );
    service.setDoctorOwnedPatientsForTesting([pat], ownerDoctorId: 'doc_test_lang_1');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorPatientRecordScreen(patient: pat),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Telugu'), findsOneWidget);

    // Patient updates preferred language to Hindi & English
    service.upsertPatientLanguagesInCache(
      patientId: 'pat_live_1',
      phone: '9888877777',
      languages: const ['Hindi', 'English'],
    );
    await tester.pumpAndSettle();

    expect(find.text('Hindi, English'), findsOneWidget);
    expect(find.text('Telugu'), findsNothing);
  });

  testWidgets('6. Different patients with different languages show their own exact language in Appointment Details & My Patients', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final service = PatientProblemService();
    final patTelugu = PatientProfile(
      id: 'pat_raghu_a',
      name: 'Raghu A',
      phone: '9100000001',
      city: 'Hyderabad',
      languages: const ['Telugu'],
    );
    final patMulti = PatientProfile(
      id: 'pat_pooja_b',
      name: 'Pooja B',
      phone: '9100000002',
      city: 'Warangal',
      languages: const ['Hindi', 'Telugu', 'English'],
    );
    final patNone = PatientProfile(
      id: 'pat_anu_c',
      name: 'Anu C',
      phone: '9100000003',
      city: 'Guntur',
      languages: const [],
    );

    service.setPatientsForTesting([patTelugu, patMulti, patNone]);
    service.setDoctorOwnedPatientsForTesting([patTelugu, patMulti, patNone], ownerDoctorId: 'doc_test_lang_1');

    final todayYmd = DateTime.now().toIso8601String().split('T').first;
    service.addTestRequest(
      PatientConsultationRequest(
        id: 'appt_telugu_1',
        patientId: 'pat_raghu_a',
        patientName: 'Raghu A',
        patientPhone: '9100000001',
        patientLanguages: const ['Telugu'],
        problemCategory: 'General Checkup',
        problemDescription: 'Fever',
        severity: 'Mild',
        submittedAt: DateTime.now(),
        confirmedDate: todayYmd,
        confirmedTimeSlot: '10:00 AM',
        status: 'CONFIRMED',
        assignedDoctorId: 'doc_test_lang_1',
        assignedDoctorName: 'Dr. Jai',
        city: 'Hyderabad',
      ),
    );
    service.addTestRequest(
      PatientConsultationRequest(
        id: 'appt_none_2',
        patientId: 'pat_anu_c',
        patientName: 'Anu C',
        patientPhone: '9100000003',
        patientLanguages: const [],
        problemCategory: 'Chest Pain',
        problemDescription: 'Consultation',
        severity: 'Moderate',
        submittedAt: DateTime.now(),
        confirmedDate: todayYmd,
        confirmedTimeSlot: '11:00 AM',
        status: 'CONFIRMED',
        assignedDoctorId: 'doc_test_lang_1',
        assignedDoctorName: 'Dr. Jai',
        city: 'Guntur',
      ),
    );

    service.addTestRequest(
      PatientConsultationRequest(
        id: 'appt_multi_3',
        patientId: 'pat_pooja_b',
        patientName: 'Pooja B',
        patientPhone: '9100000002',
        patientLanguages: const ['Hindi', 'Telugu', 'English'],
        problemCategory: 'Dental Checkup',
        problemDescription: 'Routine checkup',
        severity: 'Mild',
        submittedAt: DateTime.now(),
        confirmedDate: todayYmd,
        confirmedTimeSlot: '12:00 PM',
        status: 'CONFIRMED',
        assignedDoctorId: 'doc_test_lang_1',
        assignedDoctorName: 'Dr. Jai',
        city: 'Warangal',
      ),
    );

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: DentistTimelineScreen(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    // Today tab previews the latest 2 appointments; verify their exact patient languages (never doctor's Tamil/Kannada)
    expect(find.text('Preferred Language: Hindi, Telugu, English'), findsOneWidget);
    expect(find.text('Preferred Language: Not Provided'), findsOneWidget);
    expect(find.textContaining('Tamil'), findsNothing);

    // Switch to My Patients tab via BottomNavigationBar — all 3 patients appear with their own exact languages
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text('Patients'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    expect(find.text('Preferred Language: Telugu'), findsOneWidget);
    expect(find.text('Preferred Language: Hindi, Telugu, English'), findsOneWidget);
    expect(find.text('Preferred Language: Not Provided'), findsOneWidget);
    expect(find.textContaining('Tamil'), findsNothing);
  });

  testWidgets('7. ReferralDetailsContent displays referred patient preferred language (never doctor language)', (tester) async {
    final refWithLang = PatientReferral.fromJson({
      'id': 'ref_lang_1',
      'referrerPatientId': 'doc_other',
      'referrerName': 'Dr. Sharma',
      'referrerType': 'Doctor',
      'referredPatientId': 'pat_telugu_99',
      'referredPatientName': 'Harshi',
      'referredPatientMobile': '+91 9876543210',
      'referredPatientLanguages': ['Telugu', 'English'],
      'referredPatientPreferredLanguage': 'Telugu, English',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Chest discomfort',
      'doctorId': 'doc_test_lang_1',
      'doctorName': 'Dr. Jai',
      'doctorLanguages': ['Tamil', 'Kannada'],
      'status': 'Pending',
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReferralDetailsContent(referral: refWithLang),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('referral_patient_preferred_language_row')), findsOneWidget);
    expect(find.text('Preferred Language:'), findsOneWidget);
    expect(find.text('Telugu, English'), findsOneWidget);
    expect(find.textContaining('Tamil'), findsNothing);

    // Now verify unset referral patient language displays "Not Provided"
    final refWithoutLang = PatientReferral.fromJson({
      'id': 'ref_lang_2',
      'referrerPatientId': 'doc_other',
      'referrerName': 'Dr. Sharma',
      'referrerType': 'Doctor',
      'referredPatientId': 'pat_unset_99',
      'referredPatientName': 'Nandu',
      'referredPatientMobile': '+91 9876543211',
      'requiredSpecialist': 'Cardiology',
      'clinicalComplaint': 'Follow up',
      'doctorId': 'doc_test_lang_1',
      'doctorName': 'Dr. Jai',
      'doctorLanguages': ['Tamil', 'Kannada'],
      'status': 'Pending',
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReferralDetailsContent(referral: refWithoutLang),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Not Provided'), findsOneWidget);
    expect(find.textContaining('Tamil'), findsNothing);
  });

  testWidgets('8. DoctorVisitsCalendar displays each patient\'s registered preferred language and Not Provided for unset patients', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final now = DateTime.now();
    final todayYmd =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

    final appts = <PatientConsultationRequest>[
      PatientConsultationRequest(
        id: 'cal_appt_telugu',
        patientId: 'pat_anu_telugu',
        patientName: 'Anu',
        patientPhone: '9063663180',
        patientLanguages: const ['Telugu'],
        problemCategory: 'Cardiology',
        problemDescription: 'Chest Pain',
        severity: 'Moderate',
        submittedAt: now,
        confirmedDate: todayYmd,
        confirmedTimeSlot: '10:00 AM',
        status: 'CONFIRMED',
        assignedDoctorId: 'doc_test_lang_1',
        assignedDoctorName: 'Dr. Jai',
        city: 'Hyderabad',
      ),
      PatientConsultationRequest(
        id: 'cal_appt_unset',
        patientId: 'pat_unset_2',
        patientName: 'Raju',
        patientPhone: '9000000099',
        patientLanguages: const [],
        problemCategory: 'General Checkup',
        problemDescription: 'Follow up',
        severity: 'Mild',
        submittedAt: now,
        confirmedDate: todayYmd,
        confirmedTimeSlot: '11:00 AM',
        status: 'CONFIRMED',
        assignedDoctorId: 'doc_test_lang_1',
        assignedDoctorName: 'Dr. Jai',
        city: 'Hyderabad',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DoctorVisitsCalendarSection(
                doctorId: 'doc_test_lang_1',
                doctorName: 'Dr. Jai',
                doctorSpecialty: 'Cardiology',
                assignedAppointments: appts,
                receivedReferrals: const [],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Preferred Language: Telugu'), findsOneWidget);
    expect(find.text('Preferred Language: Not Provided'), findsOneWidget);
    expect(find.textContaining('Tamil'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
