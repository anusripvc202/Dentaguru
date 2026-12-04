import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/l10n/patient_locale_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_patient_record_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PatientLocaleService().resetInMemoryOnLogout();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    PatientLocaleService().resetInMemoryOnLogout();
    await PatientProblemService().clearAllData();
  });

  test('1, 2, 3. Selecting Telugu, Hindi, Urdu, or English ALWAYS keeps Patient App UI in English & LTR while preserving preferred communication language', () async {
    final l10n = PatientLocaleService();

    for (final lang in const ['Telugu', 'Hindi', 'Urdu', 'Tamil', 'English']) {
      await l10n.setLanguage(lang, patientId: 'pat_test_1');

      // UI display locale MUST remain strictly English & LTR
      expect(l10n.languageCode, 'en');
      expect(l10n.languageName, 'English');
      expect(l10n.nativeLanguageName, 'English');
      expect(l10n.isRtl, isFalse);
      expect(l10n.t('book_appointment'), 'Book Appointment');
      expect(l10n.t('find_doctors'), 'Find Doctors');
      expect(l10n.t('health_locker'), 'Health Locker');
      expect(l10n.t('my_referrals'), 'My Referrals');
      expect(l10n.tr('Book Appointment'), 'Book Appointment');
      expect(l10n.formatTimeSlot('10:30 AM'), '10:30 AM');
      expect(l10n.formatStatus('CONFIRMED'), 'Confirmed');

      // Saved preferred communication language MUST reflect the patient's actual selection
      expect(l10n.preferredCommunicationLanguageName, lang);
    }
  });

  test('4 & 6. Logout/login & app restart restore preferred communication language while keeping UI strictly English', () async {
    final l10n = PatientLocaleService();
    final service = PatientProblemService();
    service.currentPatient = PatientProfile(
      id: 'pat_telugu_99',
      name: 'Raghu',
      phone: '9000000011',
      city: 'Hyderabad',
      languages: const ['Telugu'],
    );

    // Save Telugu as patient preferred language
    await service.updatePatientLanguages(['Telugu'], preferredLanguage: 'Telugu');
    expect(service.currentPatient.languages, ['Telugu']);
    expect(l10n.preferredCommunicationLanguageName, 'Telugu');
    expect(l10n.languageCode, 'en');
    expect(l10n.t('book_appointment'), 'Book Appointment');

    // Simulate logout
    l10n.resetInMemoryOnLogout();
    expect(l10n.languageCode, 'en');

    // Simulate app restart & login restore with server preferredLanguage = 'Telugu'
    final restored = await l10n.restoreLanguageForPatient(
      patientId: 'pat_telugu_99',
      serverPreferredLanguage: 'Telugu',
      fallbackLanguages: const ['Telugu'],
    );
    expect(restored.englishName, 'Telugu');
    expect(l10n.preferredCommunicationLanguageName, 'Telugu');

    // UI remains 100% English after restore
    expect(l10n.languageCode, 'en');
    expect(l10n.t('find_doctors'), 'Find Doctors');
    expect(l10n.t('preferred_languages'), 'PREFERRED COMMUNICATION LANGUAGES');
  });

  testWidgets('5 & 7. PatientLocaleScope renders English LTR UI even when patient prefers Telugu/Urdu, and Doctor Dashboard displays the patient preferred language', (tester) async {
    final l10n = PatientLocaleService();
    await l10n.setLanguage('Telugu', patientId: 'pat_scope_1');

    await tester.pumpWidget(
      MaterialApp(
        home: PatientLocaleScope(
          child: Builder(
            builder: (context) {
              return Scaffold(
                body: Column(
                  children: [
                    Text(context.pl10n.t('book_appointment')),
                    Text(context.pl10n.t('find_doctors')),
                    Text(context.pl10n.t('health_locker')),
                    Text('Direction: ${Directionality.of(context).name}'),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Book Appointment'), findsOneWidget);
    expect(find.text('Find Doctors'), findsOneWidget);
    expect(find.text('Health Locker'), findsOneWidget);
    expect(find.text('Direction: ltr'), findsOneWidget);

    // Doctor Dashboard -> Patient Details displays the patient's preferred language (Telugu, Hindi) while staying in English
    final pat = PatientProfile(
      id: 'pat_scope_1',
      name: 'Raghu',
      phone: '9000000011',
      city: 'Hyderabad',
      languages: const ['Telugu', 'Hindi'],
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DoctorPatientRecordScreen(patient: pat),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Patient record'), findsOneWidget);
    expect(find.text('Patient Preferred Language:'), findsOneWidget);
    expect(find.text('Telugu, Hindi'), findsOneWidget);
  });
}
