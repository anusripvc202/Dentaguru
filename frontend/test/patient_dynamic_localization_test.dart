import 'package:dentaguru/core/l10n/patient_l10n_keys.dart';
import 'package:dentaguru/core/l10n/patient_locale_service.dart';
import 'package:dentaguru/core/l10n/translations/en.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/widgets/whatsapp_chat_modal.dart';
import 'package:dentaguru/features/patient/presentation/screens/ai_triage_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_profile_completion_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/talk_to_dentist_now_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/about_dentaguru_banner.dart';
import 'package:dentaguru/features/patient/presentation/widgets/appointment_management_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/health_locker_upload_sheet.dart';
import 'package:dentaguru/features/patient/presentation/widgets/refer_friend_dialog.dart';
import 'package:dentaguru/features/patient/presentation/widgets/share_app_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SessionService().clearSession();
    await PatientLocaleService().setLanguage('English', patientId: '');
  });

  tearDown(() async {
    await SessionService().clearSession();
    await PatientLocaleService().setLanguage('English', patientId: '');
  });

  DoctorModel sampleDoctor() {
    return DoctorModel(
      id: 'doc_l10n_1',
      userId: 'doc_user_l10n_1',
      name: 'Dr. Kavitha Nair',
      email: 'kavitha@example.com',
      phone: '9876543210',
      specialty: 'Dentistry',
      qualification: 'MDS Orthodontics',
      clinicName: 'Smile Care Dental Clinic',
      clinicAddress: '12 Jubilee Hills, Hyderabad',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500033',
      experienceYears: 11,
      rating: 4.9,
      reviewCount: 42,
      status: 'Available',
      nextAvailableSlots: const ['10:30 AM', '04:00 PM'],
      consultationFee: '₹500',
      languages: const ['English', 'Telugu', 'Hindi'],
      onlineConsultationEnabled: true,
      inPersonConsultationEnabled: true,
    );
  }

  ClinicModel sampleClinic() {
    return ClinicModel(
      id: 'clinic_l10n_1',
      userId: 'clinic_user_l10n_1',
      clinicName: 'Apollo Care Clinic',
      location: 'Banjara Hills, Hyderabad',
      clinicAddress: 'Road No 12, Banjara Hills',
      city: 'Hyderabad',
      state: 'Telangana',
      pincode: '500034',
      phone: '9123456780',
    );
  }

  group('Patient App Dynamic Localization — Translation Dictionaries & Formatting', () {
    test('All 12 supported languages exist and define non-empty translations for every key', () {
      expect(kPatientSupportedLanguages.length, 12);
      final expectedEnglishNames = <String>[
        'English',
        'Hindi',
        'Marathi',
        'Tamil',
        'Telugu',
        'Kannada',
        'Malayalam',
        'Bengali',
        'Gujarati',
        'Punjabi',
        'Urdu',
        'Odia',
      ];
      expect(
        kPatientSupportedLanguages.map((e) => e.englishName).toList(),
        equals(expectedEnglishNames),
      );

      for (final lang in kPatientSupportedLanguages) {
        final dict = PatientLocaleService.dictionaryForCode(lang.code);
        for (final key in kPatientTranslationsEn.keys) {
          expect(
            dict.containsKey(key),
            isTrue,
            reason: 'Missing key "$key" in language "${lang.englishName}" (${lang.code})',
          );
          expect(
            (dict[key] ?? '').trim().isNotEmpty,
            isTrue,
            reason: 'Empty translation for "$key" in language "${lang.englishName}" (${lang.code})',
          );
        }
      }
    });

    test('Core examples translate accurately for English, Telugu, Hindi, and Urdu RTL', () async {
      final svc = PatientLocaleService();

      await svc.setLanguage('English');
      expect(svc.t('book_appointment'), 'Book Appointment');
      expect(svc.isRtl, isFalse);

      await svc.setLanguage('Telugu');
      expect(svc.t('book_appointment'), 'అపాయింట్‌మెంట్ బుక్ చేయండి');
      expect(svc.formatTimeSlot('10:30 AM'), contains('ఉదయం'));
      expect(svc.isRtl, isFalse);

      await svc.setLanguage('Hindi');
      expect(svc.t('book_appointment'), 'अपॉइंटमेंट बुक करें');
      expect(svc.formatTimeSlot('04:00 PM'), contains('शाम'));
      expect(svc.isRtl, isFalse);

      await svc.setLanguage('Urdu');
      expect(svc.isRtl, isTrue);
      expect(svc.t('book_appointment'), isNot('Book Appointment'));
    });

    test('Selected language persists per Patient ID across logout and re-login', () async {
      final svc = PatientLocaleService();

      // Patient A selects Telugu
      await svc.setLanguage('Telugu', patientId: 'pat_alpha');
      expect(svc.languageCode, 'te');

      // Logout resets active in-memory language back to English without erasing saved pref
      await SessionService().clearSession();
      expect(svc.languageCode, 'en');

      // Patient B selects Hindi
      await svc.setLanguage('Hindi', patientId: 'pat_beta');
      expect(svc.languageCode, 'hi');

      // Logout resets in-memory language back to English
      await SessionService().clearSession();
      expect(svc.languageCode, 'en');

      // Patient A logs back in -> automatically restores Telugu!
      final restoredA = await svc.restoreLanguageForPatient(patientId: 'pat_alpha');
      expect(restoredA.code, 'te');
      expect(svc.languageCode, 'te');

      // Patient B logs back in -> automatically restores Hindi!
      final restoredB = await svc.restoreLanguageForPatient(patientId: 'pat_beta');
      expect(restoredB.code, 'hi');
      expect(svc.languageCode, 'hi');
    });
  });

  group('Patient App Dynamic Localization — Live Switching & UI Coverage', () {
    testWidgets(
      'Switching language in Patient Profile immediately translates the entire Patient Dashboard without restart and preserves Patient Name',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final service = PatientProblemService();
        service.updatePatientProfile(
          id: 'pat_live_switch_1',
          name: 'Ananya Rao',
          email: 'ananya@example.com',
          phone: '9876543210',
          age: '29',
          gender: 'Female',
          bloodGroup: 'O+',
          emergencyContact: '9876543210',
          address: 'Madhapur',
          city: 'Hyderabad',
          pincode: '500081',
          state: 'Telangana',
          languages: const ['English'],
          syncRemote: false,
        );

        await SessionService().saveSession(
          token: 'test-token-pat-1',
          role: 'Patient',
          userId: 'pat_live_switch_1',
          phone: '9876543210',
          name: 'Ananya Rao',
        );

        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: PatientDashboardScreen(initialTabIndex: 4),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // Initial English state
        expect(find.text('Profile'), findsOneWidget);
        expect(find.text('Ananya Rao'), findsOneWidget);

        // Tap Telugu chip -> instant update with no logout/restart
        final teluguChip = find.byKey(const Key('profile_lang_chip_Telugu'));
        await tester.ensureVisible(teluguChip);
        await tester.tap(teluguChip);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(PatientLocaleService().languageCode, 'te');
        expect(find.text(PatientLocaleService().t('profile')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('edit_profile')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('sign_out')), findsOneWidget);
        // Patient's personal name MUST NOT be translated
        expect(find.text('Ananya Rao'), findsOneWidget);

        // Return to Home tab -> verify Home tab and bottom nav are in Telugu
        await tester.tap(find.byKey(const Key('profile_back_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.text(PatientLocaleService().t('nav_home')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('nav_find')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('nav_visits')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('nav_locker')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('my_favourite_clinics')), findsOneWidget);
        expect(find.text('Ananya Rao'), findsOneWidget);

        // Switch live to Hindi -> verify immediate rebuild in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_live_switch_1');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.text(PatientLocaleService().t('nav_home')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('my_favourite_clinics')), findsOneWidget);
        expect(find.text('Ananya Rao'), findsOneWidget);

        // Verify RTL Urdu renders cleanly without RenderFlex overflow
        await PatientLocaleService().setLanguage('Urdu', patientId: 'pat_live_switch_1');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text(PatientLocaleService().t('nav_home')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'FindDoctorsScreen, DoctorProfileScreen (Patient mode), MyFavouriteClinicsScreen, ReferAFriendScreen, AppointmentManagementDialog & HealthLockerUploadSheet translate UI labels while keeping entity names untouched',
      (tester) async {
        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = sampleDoctor();
        final clinic = sampleClinic();
        final service = PatientProblemService();
        await service.clearAllData();
        service.addTestDoctor(doc);
        service.addTestClinic(clinic);

        // 1. FindDoctorsScreen in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_screens');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: FindDoctorsScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('find_doctors')), findsWidgets);
        expect(find.text('అపాయింట్‌మెంట్ బుక్ చేయండి'), findsWidgets);
        // Doctor & clinic names MUST NOT be translated
        expect(find.text('Dr. Kavitha Nair'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 2. DoctorProfileScreen (Patient mode) in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_screens');
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(home: DoctorProfileScreen(doctor: doc)),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('doctor_profile')), findsWidgets);
        expect(find.text('Dr. Kavitha Nair'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 3. MyFavouriteClinicsScreen in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_screens');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: MyFavouriteClinicsScreen(initialTabIndex: 1)),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('my_favourite_clinics')), findsOneWidget);
        expect(find.text('Apollo Care Clinic'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 4. ReferAFriendScreen in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_screens');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: ReferAFriendScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('refer_a_friend')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('send_referral')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 5. AppointmentManagementDialog in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_screens');
        final appt = PatientConsultationRequest(
          id: 'appt_l10n_1',
          patientId: 'pat_screens',
          patientName: 'Ananya Rao',
          patientPhone: '9876543210',
          problemCategory: 'Dental Checkup',
          problemDescription: 'Routine checkup',
          severity: 'Mild',
          status: 'Confirmed',
          submittedAt: DateTime(2026, 12, 1),
          assignedDoctorId: doc.id,
          assignedDoctorName: doc.name,
          assignedDoctorClinic: doc.clinicName,
          confirmedDate: '2026-12-10',
          confirmedTimeSlot: '10:30 AM',
          consultationMode: 'In-Person',
        );
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(body: AppointmentManagementDialog(appointment: appt)),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('appointment_details')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('reschedule')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('cancel_visit')), findsOneWidget);
        expect(find.text('Dr. Kavitha Nair'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 6. HealthLockerUploadSheet in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_screens');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(body: HealthLockerUploadSheet()),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text(PatientLocaleService().t('upload_document')), findsWidgets);
        expect(find.text(PatientLocaleService().t('health_records')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('prescriptions')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('medical_reports')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Non-Patient isolation: Admin/Clinic views and outside-scope ShareAppSection remain strictly English even when Patient App is set to Telugu',
      (tester) async {
        final doc = sampleDoctor();
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_isolated');
        expect(PatientLocaleService().languageCode, 'te');

        // Admin FindDoctorsScreen remains English
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: FindDoctorsScreen(isAdminView: true)),
          ),
        );
        await tester.pump();
        expect(find.text('Doctors Directory'), findsOneWidget);
        expect(find.text('Back'), findsOneWidget);

        // Admin DoctorProfileScreen remains English
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(home: DoctorProfileScreen(doctor: doc, isAdminView: true)),
          ),
        );
        await tester.pump();
        expect(find.text('Doctor Profile (Admin)'), findsOneWidget);
        expect(find.text('Back'), findsOneWidget);

        // ShareAppSection outside PatientLocaleScope (as on Doctor/Clinic screens) remains English
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(body: ShareAppSection()),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Share App'), findsOneWidget);
        expect(find.text('Copy Link'), findsOneWidget);

        // WhatsAppChatModal in Doctor mode remains strictly English even when Patient App is Telugu
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: WhatsAppChatModal(
                  patientName: 'Ananya Rao',
                  doctorName: 'Dr. Kavitha Nair',
                  currentUserRole: 'Dentist',
                  patientId: 'pat_isolated',
                  doctorId: 'doc_l10n_1',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Messages are end-to-end encrypted.'), findsOneWidget);
        expect(find.text('Message'), findsOneWidget);
      },
    );

    testWidgets(
      'Extended Patient modules (AI Triage, Talk to Doctor, Book Visit Flow, Refer Friend Dialog, Profile Completion, About Banner & Patient Chat) translate cleanly into Telugu and Hindi',
      (tester) async {
        tester.view.physicalSize = const Size(420, 920);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final doc = sampleDoctor();
        final service = PatientProblemService();
        await service.clearAllData();
        service.addTestDoctor(doc);

        // 1. Format helpers for specialty, gender, mode, severity, health category
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_ext');
        expect(PatientLocaleService().formatSpecialty('Cardiology'), 'కార్డియాలజీ (హృద్రోగ విభాగం)');
        expect(PatientLocaleService().formatGender('Female'), PatientLocaleService().t('gender_female'));
        expect(PatientLocaleService().formatConsultationMode('Online'), PatientLocaleService().t('online'));
        expect(PatientLocaleService().formatSeverity('Urgent'), PatientLocaleService().t('severity_urgent'));
        expect(PatientLocaleService().formatHealthCategory('Lab Reports'), PatientLocaleService().t('lab_reports'));

        // 2. Patient Chat in Telugu (keeps Doctor name untouched!)
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: WhatsAppChatModal(
                  patientName: 'Ananya Rao',
                  doctorName: 'Dr. Kavitha Nair',
                  currentUserRole: 'Patient',
                  patientId: 'pat_ext',
                  doctorId: 'doc_l10n_1',
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(PatientLocaleService().t('messages_encrypted')), findsOneWidget);
        expect(find.text('Dr. Kavitha Nair'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 3. AI Triage Screen in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_ext');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: AiTriageScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(PatientLocaleService().t('medical_specialty')), findsWidgets);
        expect(find.text(PatientLocaleService().t('describe_symptoms')), findsWidgets);
        expect(tester.takeException(), isNull);

        // 4. Talk to Doctor Now in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_ext');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: TalkToDentistNowScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(PatientLocaleService().t('connect_me_now')), findsWidgets);
        expect(tester.takeException(), isNull);

        // 5. ReferFriendDialog in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_ext');
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: PatientLocaleScope(
                  child: ReferFriendDialog(patientService: service),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(PatientLocaleService().t('refer_friend_grow')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('my_referrals_summary')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 6. BookVisitFlowDialog in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_ext');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: BookVisitFlowDialog(),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(PatientLocaleService().t('next_select_date_time')), findsOneWidget);
        expect(find.text('Dr. Kavitha Nair'), findsWidgets);
        expect(tester.takeException(), isNull);

        // 7. PatientProfileCompletionScreen in Hindi
        await PatientLocaleService().setLanguage('Hindi', patientId: 'pat_ext');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(home: PatientProfileCompletionScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.text(PatientLocaleService().t('verified')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('gender_male')), findsOneWidget);
        expect(find.text(PatientLocaleService().t('gender_female')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // 8. AboutDentaGuruBanner in Telugu
        await PatientLocaleService().setLanguage('Telugu', patientId: 'pat_ext');
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: PatientLocaleScope(child: AboutDentaGuruBanner()),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text(PatientLocaleService().t('about_gs_health')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
