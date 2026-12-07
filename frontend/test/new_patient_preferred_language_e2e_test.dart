import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/l10n/patient_locale_service.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_patient_record_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugFetchCurrentPatientProfileOverride = null;
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugLastUpdatePatientProfilePayload = null;
    ApiService.debugFetchPatientsOverride = null;
    PatientLocaleService().resetInMemoryOnLogout();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchCurrentPatientProfileOverride = null;
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugLastUpdatePatientProfilePayload = null;
    ApiService.debugFetchPatientsOverride = null;
    PatientLocaleService().resetInMemoryOnLogout();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  testWidgets(
    '1. Newly registered patients selecting English, Telugu, Hindi, and Tamil immediately see their exact Preferred Communication Language in Patient Dashboard while keeping UI in English',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final cases = <({String id, String name, String phone, String lang})>[
        (id: 'pat_new_en', name: 'Aarav En', phone: '9100000001', lang: 'English'),
        (id: 'pat_new_te', name: 'Lakshmi Te', phone: '9100000002', lang: 'Telugu'),
        (id: 'pat_new_hi', name: 'Rohan Hi', phone: '9100000003', lang: 'Hindi'),
        (id: 'pat_new_ta', name: 'Karthik Ta', phone: '9100000004', lang: 'Tamil'),
      ];

      for (final c in cases) {
        // Simulate clean new patient onboarding
        await SessionService().clearSession();
        await PatientProblemService().clearPatientSessionCache();
        PatientLocaleService().resetInMemoryOnLogout();

        ApiService.debugFetchCurrentPatientProfileOverride = ({String? patientId}) async {
          expect(patientId, c.id);
          return {
            'id': c.id,
            'name': c.name,
            'phone': c.phone,
            'role': 'Patient',
            'city': 'Hyderabad',
            'pincode': '500081',
            'languages': <String>[c.lang],
            'preferredLanguage': c.lang,
            'preferred_language': c.lang,
          };
        };

        // Simulate post-registration state (even if local cache starts empty before API sync completes)
        await SessionService().saveSession(
          token: 'jwt_${c.id}',
          role: 'Patient',
          userId: c.id,
          phone: c.phone,
          name: c.name,
          metadata: {
            'accountUserId': c.id,
            'city': 'Hyderabad',
            'pincode': '500081',
            'languages': <String>[c.lang],
            'preferredLanguage': c.lang,
          },
        );
        PatientProblemService().updatePatientProfile(
          id: c.id,
          name: c.name,
          email: '',
          phone: c.phone,
          age: '28',
          gender: 'Male',
          bloodGroup: 'O+',
          emergencyContact: c.phone,
          city: 'Hyderabad',
          pincode: '500081',
          languages: <String>[c.lang],
          syncRemote: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const PatientDashboardScreen(initialTabIndex: 4),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        // 1. Exact Preferred Communication Language badge shown immediately
        final badge = find.byKey(const Key('active_app_language_badge'));
        expect(badge, findsOneWidget, reason: c.lang);
        expect(
          find.descendant(of: badge, matching: find.text('Preferred: ${c.lang}')),
          findsOneWidget,
          reason: 'Dashboard must show Preferred: ${c.lang}',
        );

        // 2. Entire Patient App UI remains strictly English
        expect(find.text('PREFERRED COMMUNICATION LANGUAGES'), findsOneWidget);
        expect(find.text('Edit Profile'), findsOneWidget);
        expect(PatientLocaleService().languageCode, 'en');

        // 3. Doctor Dashboard -> Patient Details shows the exact same preferred language
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: DoctorPatientRecordScreen(
                patient: PatientProblemService().currentPatient,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.text('Patient Preferred Language:'), findsOneWidget);
        expect(find.text(c.lang), findsOneWidget);
      }
    },
  );

  testWidgets(
    '2. Patient with no selected language displays "Not Provided" (never fabricated English), and independent sessions never leak languages across patients',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Patient A (existing Telugu patient)
      await SessionService().saveSession(
        token: 'jwt_pat_a',
        role: 'Patient',
        userId: 'pat_a',
        phone: '9111111111',
        name: 'Existing Telugu',
        metadata: {
          'languages': const ['Telugu'],
          'preferredLanguage': 'Telugu',
        },
      );
      PatientProblemService().updatePatientProfile(
        id: 'pat_a',
        name: 'Existing Telugu',
        email: '',
        phone: '9111111111',
        age: '34',
        gender: 'Female',
        bloodGroup: 'A+',
        emergencyContact: '9111111111',
        city: 'Hyderabad',
        languages: const ['Telugu'],
        syncRemote: false,
      );

      // Logout Patient A & login Patient B who has NO language saved
      await SessionService().clearSession();
      await PatientProblemService().clearPatientSessionCache();
      PatientLocaleService().resetInMemoryOnLogout();

      ApiService.debugFetchCurrentPatientProfileOverride = ({String? patientId}) async => {
        'id': 'pat_b_unset',
        'name': 'New Unset Patient',
        'phone': '9222222222',
        'role': 'Patient',
        'city': 'Pune',
        'languages': const <String>[],
        'preferredLanguage': '',
      };

      await SessionService().saveSession(
        token: 'jwt_pat_b',
        role: 'Patient',
        userId: 'pat_b_unset',
        phone: '9222222222',
        name: 'New Unset Patient',
        metadata: {
          'languages': const <String>[],
          'preferredLanguage': '',
        },
      );
      PatientProblemService().updatePatientProfile(
        id: 'pat_b_unset',
        name: 'New Unset Patient',
        email: '',
        phone: '9222222222',
        age: '',
        gender: '',
        bloodGroup: '',
        emergencyContact: '9222222222',
        city: 'Pune',
        languages: const <String>[],
        syncRemote: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const PatientDashboardScreen(initialTabIndex: 4),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final badge = find.byKey(const Key('active_app_language_badge'));
      expect(
        find.descendant(of: badge, matching: find.text('Preferred: Not Provided')),
        findsOneWidget,
      );
      expect(PatientProblemService().currentPatient.cleanLanguages, isEmpty);
    },
  );

  testWidgets(
    '3. Edit Profile updates Preferred Communication Language, sends languages + preferredLanguage to backend, and persists across app restart (SessionService.restoreSession)',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      List<String> serverLangs = <String>['Telugu'];
      ApiService.debugFetchCurrentPatientProfileOverride = ({String? patientId}) async => {
        'id': 'pat_edit_1',
        'name': 'Suresh Kumar',
        'phone': '9333333333',
        'role': 'Patient',
        'city': 'Hyderabad',
        'pincode': '500081',
        'languages': serverLangs,
        'preferredLanguage': serverLangs.join(', '),
      };
      ApiService.debugUpdatePatientProfileOverride = ({
        required String patientId,
        String? pincode,
        String? age,
        String? gender,
        String? profilePhoto,
        String? name,
        String? city,
        bool completeProfile = true,
      }) async {
        final sentLangs = ApiService.debugLastUpdatePatientProfilePayload?['languages'];
        if (sentLangs is List) {
          serverLangs = sentLangs.map((e) => e.toString()).toList();
        }
        return {'success': true};
      };

      await SessionService().saveSession(
        token: 'jwt_edit_1',
        role: 'Patient',
        userId: 'pat_edit_1',
        phone: '9333333333',
        name: 'Suresh Kumar',
        metadata: {
          'city': 'Hyderabad',
          'pincode': '500081',
          'languages': const ['Telugu'],
          'preferredLanguage': 'Telugu',
        },
      );
      PatientProblemService().updatePatientProfile(
        id: 'pat_edit_1',
        name: 'Suresh Kumar',
        email: '',
        phone: '9333333333',
        age: '31',
        gender: 'Male',
        bloodGroup: 'B+',
        emergencyContact: '9333333333',
        city: 'Hyderabad',
        pincode: '500081',
        languages: const ['Telugu'],
        syncRemote: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const PatientDashboardScreen(initialTabIndex: 4),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Open Edit Profile sheet
      await tester.tap(find.byKey(const Key('edit_profile_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Scroll inside Edit Profile sheet without pumpAndSettle (dashboard has repeating pulse animation)
      final sheetScroll = find.byType(SingleChildScrollView).last;
      await tester.drag(sheetScroll, const Offset(0, -320));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      // Unselect Telugu, select Tamil
      final teluguChip = find.byKey(const Key('edit_profile_lang_chip_Telugu'));
      final tamilChip = find.byKey(const Key('edit_profile_lang_chip_Tamil'));
      expect(teluguChip, findsOneWidget);
      expect(tamilChip, findsOneWidget);
      await tester.tap(teluguChip);
      await tester.pump();
      await tester.tap(tamilChip);
      await tester.pump();

      await tester.drag(sheetScroll, const Offset(0, -240));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final saveBtn = find.byKey(const Key('save_profile_changes_button'));
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify payload sent to backend
      expect(ApiService.debugLastUpdatePatientProfilePayload?['languages'], ['Tamil']);
      expect(ApiService.debugLastUpdatePatientProfilePayload?['preferredLanguage'], 'Tamil');

      // Verify dashboard updated immediately
      final badge = find.byKey(const Key('active_app_language_badge'));
      expect(
        find.descendant(of: badge, matching: find.text('Preferred: Tamil')),
        findsOneWidget,
      );

      // Simulate full app restart (in-memory patient cleared, restored from SessionService)
      PatientProblemService().currentPatient = PatientProfile();
      PatientLocaleService().resetInMemoryOnLogout();
      await tester.runAsync(() => SessionService().restoreAppSession());
      await tester.pump();

      expect(PatientProblemService().currentPatient.cleanLanguages, ['Tamil']);
      expect(PatientLocaleService().languageCode, 'en');
    },
  );
}
