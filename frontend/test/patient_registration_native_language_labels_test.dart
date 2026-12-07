import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_profile_completion_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  Widget buildHarness({
    required UserRole role,
    required Set<String> selectedLanguages,
    required ValueChanged<String> onToggle,
    double textScale = 1.0,
  }) {
    final formKey = GlobalKey<FormState>();
    return MaterialApp(
      theme: AppTheme.lightTheme,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: GsHealthRegistrationView(
          formKey: formKey,
          selectedRole: role,
          isAuthorizedAdminPortal: false,
          isOtpVerified: true,
          verifiedPhone: '9876543210',
          isRegistering: false,
          nameController: TextEditingController(),
          cityController: TextEditingController(),
          pincodeController: TextEditingController(),
          emailController: TextEditingController(),
          phoneController: TextEditingController(),
          locationController: TextEditingController(),
          licenseNoController: TextEditingController(),
          qualificationController: TextEditingController(),
          clinicNameController: TextEditingController(),
          clinicAddressController: TextEditingController(),
          experienceController: TextEditingController(),
          adminEmployeeIdController: TextEditingController(),
          adminDeptController: TextEditingController(),
          selectedAdminRoleType: 'Admin',
          selectedSpecialty: 'General Medicine',
          specialtyOptions: const ['General Medicine'],
          selectedLanguages: selectedLanguages,
          selectedLatitude: null,
          selectedLongitude: null,
          selectedMapLocationName: null,
          selectedPlaceId: '',
          pickedImageBytes: null,
          pickedImageName: null,
          mobileOtpSectionBuilder: () => const SizedBox.shrink(),
          onRoleSelected: (_) {},
          onLanguageToggled: onToggle,
          onAdminRoleTypeChanged: (_) {},
          onSpecialtyChanged: (_) {},
          onPickImage: () {},
          onPickCameraImage: () {},
          onRemoveImage: () {},
          onOpenMapPicker: () {},
          onContinuePressed: () {},
          onUseAnotherNumber: () {},
          onOpenAdminSignIn: () {},
        ),
      ),
    );
  }

  testWidgets(
    '1. Patient Registration renders all 10 native language scripts and preserves exact canonical English values on select/deselect without overflow',
    (tester) async {
      const expectedNativeLabels = <String, String>{
        'English': 'English',
        'Hindi': 'हिन्दी',
        'Telugu': 'తెలుగు',
        'Tamil': 'தமிழ்',
        'Kannada': 'ಕನ್ನಡ',
        'Malayalam': 'മലയാളം',
        'Marathi': 'मराठी',
        'Bengali': 'বাংলা',
        'Gujarati': 'ગુજરાતી',
        'Urdu': 'اردو',
      };

      for (final viewport in const [
        (size: Size(320, 640), scale: 1.0),
        (size: Size(360, 740), scale: 1.25),
        (size: Size(390, 844), scale: 1.0),
      ]) {
        tester.view.physicalSize = viewport.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final selected = <String>{'English'};
        final toggledHistory = <String>[];

        await tester.pumpWidget(
          StatefulBuilder(
            builder: (ctx, setState) => buildHarness(
              role: UserRole.patient,
              selectedLanguages: selected,
              textScale: viewport.scale,
              onToggle: (lang) {
                toggledHistory.add(lang);
                setState(() {
                  if (!selected.remove(lang)) {
                    selected.add(lang);
                  }
                });
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify all 10 native scripts appear inside their exact canonical keys
        for (final entry in expectedNativeLabels.entries) {
          final chip = find.byKey(Key('reg_lang_chip_${entry.key}'));
          expect(chip, findsOneWidget, reason: 'Missing chip for ${entry.key}');
          expect(
            find.descendant(of: chip, matching: find.text(entry.value)),
            findsOneWidget,
            reason: 'Expected native script "${entry.value}" inside chip ${entry.key}',
          );
        }

        // App UI labels remain strictly in English
        expect(find.text('PREFERRED LANGUAGES'), findsOneWidget);
        expect(find.text('FULL NAME'), findsOneWidget);
        expect(find.text('CITY'), findsOneWidget);

        // Selecting తెలుగు stores 'Telugu'; selecting हिन्दी stores 'Hindi'
        await tester.ensureVisible(find.byKey(const Key('reg_lang_chip_Telugu')));
        await tester.tap(find.byKey(const Key('reg_lang_chip_Telugu')));
        await tester.pumpAndSettle();
        expect(selected.contains('Telugu'), isTrue);

        await tester.ensureVisible(find.byKey(const Key('reg_lang_chip_Hindi')));
        await tester.tap(find.byKey(const Key('reg_lang_chip_Hindi')));
        await tester.pumpAndSettle();
        expect(selected.contains('Hindi'), isTrue);

        // Deselecting Telugu removes 'Telugu' cleanly
        await tester.tap(find.byKey(const Key('reg_lang_chip_Telugu')));
        await tester.pumpAndSettle();
        expect(selected.contains('Telugu'), isFalse);
        expect(toggledHistory, containsAllInOrder(['Telugu', 'Hindi', 'Telugu']));

        // Zero RenderFlex or layout overflow exceptions
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    '2. Strict UI scope: Doctor registration language chips remain unchanged in English',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        buildHarness(
          role: UserRole.dentist,
          selectedLanguages: <String>{'English'},
          onToggle: (_) {},
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const Key('reg_lang_chip_Telugu')),
          matching: find.text('Telugu'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('reg_lang_chip_Hindi')),
          matching: find.text('Hindi'),
        ),
        findsOneWidget,
      );
      expect(find.text('తెలుగు'), findsNothing);
      expect(find.text('हिन्दी'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '3. PatientProfileCompletionScreen (Deferred Registration) displays all 10 native language scripts and submits canonical English values (Telugu/Hindi)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      await SessionService().clearSession();
      await PatientProblemService().clearAllData();
      ApiService.debugLastUpdatePatientProfilePayload = null;
      ApiService.debugUpdatePatientProfileOverride = ({
        required String patientId,
        String? pincode,
        String? age,
        String? gender,
        String? profilePhoto,
        String? name,
        String? city,
        bool completeProfile = true,
      }) async => {'success': true};
      addTearDown(() {
        ApiService.debugUpdatePatientProfileOverride = null;
        ApiService.debugLastUpdatePatientProfilePayload = null;
      });

      await SessionService().saveSession(
        token: 'jwt_native_comp',
        role: 'Patient',
        userId: 'pat-native-1',
        phone: '9888888881',
        name: 'Patient',
      );
      PatientProblemService().updatePatientProfile(
        id: 'pat-native-1',
        name: 'Patient',
        email: '',
        phone: '9888888881',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9888888881',
        city: 'Hyderabad',
        pincode: '500081',
        languages: const <String>[],
        syncRemote: false,
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const PatientProfileCompletionScreen(),
        ),
      );
      await tester.pumpAndSettle();

      const expectedNativeLabels = <String, String>{
        'English': 'English',
        'Hindi': 'हिन्दी',
        'Telugu': 'తెలుగు',
        'Tamil': 'தமிழ்',
        'Kannada': 'ಕನ್ನಡ',
        'Malayalam': 'മലയാളം',
        'Marathi': 'मराठी',
        'Bengali': 'বাংলা',
        'Gujarati': 'ગુજરાતી',
        'Urdu': 'اردو',
      };

      expect(find.textContaining('PREFERRED COMMUNICATION LANGUAGES'), findsOneWidget);
      for (final entry in expectedNativeLabels.entries) {
        final chip = find.byKey(Key('profile_completion_lang_${entry.key}'));
        expect(chip, findsOneWidget, reason: 'Missing completion chip for ${entry.key}');
        expect(
          find.descendant(of: chip, matching: find.text(entry.value)),
          findsOneWidget,
          reason: 'Expected native script "${entry.value}" for ${entry.key}',
        );
      }

      // Select తెలుగు and हिन्दी, then Save & Continue
      await tester.ensureVisible(find.byKey(const Key('profile_completion_lang_Telugu')));
      await tester.tap(find.byKey(const Key('profile_completion_lang_Telugu')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('profile_completion_lang_Hindi')));
      await tester.tap(find.byKey(const Key('profile_completion_lang_Hindi')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('profile_completion_submit_button')));
      await tester.tap(find.byKey(const Key('profile_completion_submit_button')));
      await tester.pumpAndSettle();

      expect(ApiService.debugLastUpdatePatientProfilePayload?['languages'], ['Telugu', 'Hindi']);
      expect(ApiService.debugLastUpdatePatientProfilePayload?['preferredLanguage'], 'Telugu, Hindi');
      expect(PatientProblemService().currentPatient.cleanLanguages, ['Telugu', 'Hindi']);
      expect(tester.takeException(), isNull);
    },
  );
}
