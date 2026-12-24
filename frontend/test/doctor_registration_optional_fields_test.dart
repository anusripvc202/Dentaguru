import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget buildDoctorRegistrationHarness({
    required GlobalKey<FormState> formKey,
    required TextEditingController nameController,
    required TextEditingController cityController,
    required TextEditingController qualificationController,
    required TextEditingController clinicNameController,
    required TextEditingController clinicAddressController,
    required TextEditingController stateController,
    required TextEditingController pincodeController,
    required TextEditingController experienceController,
    String? selectedSpecialty = 'Cardiology',
    Set<String> selectedLanguages = const {'English'},
    double? selectedLatitude,
    double? selectedLongitude,
    ValueChanged<String>? onLanguageToggled,
    ValueChanged<String>? onSpecialtyChanged,
    VoidCallback? onContinuePressed,
  }) {
    return MaterialApp(
      home: GsHealthRegistrationView(
        formKey: formKey,
        selectedRole: UserRole.dentist,
        selectedAdminRoleType: 'Admin',
        isAuthorizedAdminPortal: false,
        isOtpVerified: true,
        verifiedPhone: '9876543210',
        isRegistering: false,
        nameController: nameController,
        cityController: cityController,
        stateController: stateController,
        pincodeController: pincodeController,
        emailController: TextEditingController(),
        phoneController: TextEditingController(text: '9876543210'),
        locationController: TextEditingController(),
        licenseNoController: TextEditingController(),
        qualificationController: qualificationController,
        clinicNameController: clinicNameController,
        clinicAddressController: clinicAddressController,
        experienceController: experienceController,
        adminEmployeeIdController: TextEditingController(),
        adminDeptController: TextEditingController(),
        selectedSpecialty: selectedSpecialty,
        specialtyOptions: const ['Cardiology', 'General Medicine', 'Orthodontics'],
        selectedLanguages: selectedLanguages,
        selectedLatitude: selectedLatitude,
        selectedLongitude: selectedLongitude,
        selectedMapLocationName: null,
        mapLocationErrorText: null,
        pickedImageBytes: null,
        pickedImageName: null,
        mobileOtpSectionBuilder: () => const SizedBox.shrink(),
        onRoleSelected: (_) {},
        onLanguageToggled: onLanguageToggled ?? (_) {},
        onAdminRoleTypeChanged: (_) {},
        onSpecialtyChanged: onSpecialtyChanged ?? (_) {},
        onPickImage: () {},
        onOpenMapPicker: () {},
        onContinuePressed: onContinuePressed ?? () {},
        onUseAnotherNumber: () {},
        onOpenAdminSignIn: () {},
      ),
    );
  }

  void expectRedAsteriskOnLabel(WidgetTester tester, String labelPrefix) {
    final finder = find.text('$labelPrefix *');
    expect(finder, findsOneWidget);
    final textWidget = tester.widget<Text>(finder);
    final rootSpan = textWidget.textSpan as TextSpan?;
    expect(rootSpan, isNotNull);
    final children = rootSpan!.children ?? const <InlineSpan>[];
    final asteriskSpan = children.whereType<TextSpan>().firstWhere(
          (s) => s.text == ' *',
        );
    expect(asteriskSpan.style?.color, AppTheme.gsRed);
  }

  group('Doctor Registration Form — Mandatory & Optional Field Validations', () {
    testWidgets('1. Displays red (*) beside all 4 mandatory fields and (OPTIONAL) beside all 6 optional fields; passes when all 4 mandatory fields are filled and all 6 optional fields are empty', (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final formKey = GlobalKey<FormState>();

      await tester.pumpWidget(
        buildDoctorRegistrationHarness(
          formKey: formKey,
          nameController: TextEditingController(text: 'Dr. Kavitha Rao'),
          cityController: TextEditingController(text: 'Hyderabad'),
          qualificationController: TextEditingController(text: 'MBBS, MD'),
          clinicNameController: TextEditingController(),
          clinicAddressController: TextEditingController(),
          stateController: TextEditingController(),
          pincodeController: TextEditingController(),
          experienceController: TextEditingController(),
          selectedSpecialty: 'Cardiology',
          selectedLanguages: const {'English', 'Telugu'},
        ),
      );
      await tester.pumpAndSettle();

      // Verify red asterisk (*) beside all 4 mandatory fields
      expectRedAsteriskOnLabel(tester, 'DOCTOR NAME');
      expectRedAsteriskOnLabel(tester, 'LANGUAGES YOU CONSULT IN');
      expectRedAsteriskOnLabel(tester, 'SPECIALITY');
      expectRedAsteriskOnLabel(tester, 'QUALIFICATION');

      // Verify (OPTIONAL) labels on all 6 optional fields
      expect(find.text('YEARS OF PRACTICE (OPTIONAL)'), findsOneWidget);
      expect(find.text('CLINIC NAME (OPTIONAL)'), findsOneWidget);
      expect(find.text('CLINIC ADDRESS (OPTIONAL)'), findsOneWidget);
      expect(find.text('STATE (OPTIONAL)'), findsOneWidget);
      expect(find.text('PINCODE (OPTIONAL)'), findsOneWidget);
      expect(find.text('CLINIC LOCATION ON MAP (OPTIONAL)'), findsOneWidget);

      // Form validates cleanly with ALL 4 mandatory fields completed & ALL 6 optional fields empty
      expect(formKey.currentState!.validate(), isTrue);
      await tester.pump();
      expect(find.text('Please enter clinic name'), findsNothing);
      expect(find.text('Please enter clinic address'), findsNothing);
      expect(find.text('Please enter state'), findsNothing);
      expect(find.text('Please enter pincode'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. Blocks submission and shows clear validation messages when any of the 4 mandatory fields (Doctor Name, Languages, Speciality, Qualification) is missing', (tester) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final formKey = GlobalKey<FormState>();
      final nameCtrl = TextEditingController();
      final cityCtrl = TextEditingController(text: 'Hyderabad');
      final qualCtrl = TextEditingController();
      String? specialty;
      final selectedLangs = <String>{};

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return buildDoctorRegistrationHarness(
              formKey: formKey,
              nameController: nameCtrl,
              cityController: cityCtrl,
              qualificationController: qualCtrl,
              clinicNameController: TextEditingController(),
              clinicAddressController: TextEditingController(),
              stateController: TextEditingController(),
              pincodeController: TextEditingController(),
              experienceController: TextEditingController(),
              selectedSpecialty: specialty,
              selectedLanguages: selectedLangs,
              onLanguageToggled: (lang) => setState(() {
                if (selectedLangs.contains(lang)) {
                  selectedLangs.remove(lang);
                } else {
                  selectedLangs.add(lang);
                }
              }),
              onSpecialtyChanged: (spec) => setState(() => specialty = spec),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Submit with all 4 mandatory fields empty -> fails with clear inline errors
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Please enter doctor name'), findsOneWidget);
      expect(find.text('Please select at least one language you consult in'), findsOneWidget);
      expect(find.text('Please select a speciality'), findsOneWidget);
      expect(find.text('Please enter qualification'), findsOneWidget);

      // Fill Doctor Name only -> still fails on Languages, Speciality, Qualification
      nameCtrl.text = 'Dr. Arjun Reddy';
      await tester.pump();
      expect(formKey.currentState!.validate(), isFalse);

      // Open language checkbox dropdown and select English -> still fails on Speciality & Qualification
      final langTrigger = find.byKey(const Key('reg_languages_dropdown_trigger'));
      await tester.ensureVisible(langTrigger);
      await tester.tap(langTrigger);
      await tester.pump();
      final englishBox = find.byKey(const Key('reg_lang_checkbox_English'));
      await tester.ensureVisible(englishBox);
      await tester.tap(englishBox);
      await tester.pump();
      final doneBtn = find.byKey(const Key('reg_languages_dropdown_done'));
      await tester.ensureVisible(doneBtn);
      await tester.tap(doneBtn);
      await tester.pump();
      expect(find.text('Please select at least one language you consult in'), findsNothing);
      expect(formKey.currentState!.validate(), isFalse);

      // Select Speciality chip -> still fails on Qualification
      await tester.ensureVisible(find.byKey(const Key('reg_specialty_chip_Cardiology')));
      await tester.tap(find.byKey(const Key('reg_specialty_chip_Cardiology')));
      await tester.pump();
      expect(find.text('Please select a speciality'), findsNothing);
      expect(formKey.currentState!.validate(), isFalse);

      // Fill Qualification -> all 4 mandatory fields completed, all optional empty -> PASSES!
      qualCtrl.text = 'MBBS, MD';
      await tester.pump();
      expect(formKey.currentState!.validate(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. Validates partial optional fields (rejecting invalid pincode/experience) and passes when valid partial optional fields are entered', (tester) async {
      tester.view.physicalSize = const Size(420, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final formKey = GlobalKey<FormState>();
      final pincodeCtrl = TextEditingController(text: '500'); // Invalid 3-digit pincode
      final expCtrl = TextEditingController(text: '99'); // Invalid >70 years

      await tester.pumpWidget(
        buildDoctorRegistrationHarness(
          formKey: formKey,
          nameController: TextEditingController(text: 'Dr. Vikram Sen'),
          cityController: TextEditingController(text: 'Bengaluru'),
          qualificationController: TextEditingController(text: 'BDS, MDS'),
          clinicNameController: TextEditingController(text: 'GS Heart Clinic'),
          clinicAddressController: TextEditingController(),
          stateController: TextEditingController(text: 'Karnataka'),
          pincodeController: pincodeCtrl,
          experienceController: expCtrl,
          selectedSpecialty: 'Orthodontics',
          selectedLanguages: const {'English', 'Kannada'},
        ),
      );
      await tester.pumpAndSettle();

      // Invalid optional pincode and experience are caught
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Enter 6-digit pincode'), findsOneWidget);
      expect(find.text('Enter valid years of practice (0-70)'), findsOneWidget);

      // Valid partial optional values (no address, no map coordinates) -> passes cleanly
      pincodeCtrl.text = '560038';
      expCtrl.text = '10';
      await tester.pump();

      expect(formKey.currentState!.validate(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Doctor registration passes with all mandatory and all optional fields completed including map coordinates', (tester) async {
      final formKey = GlobalKey<FormState>();
      await tester.pumpWidget(
        buildDoctorRegistrationHarness(
          formKey: formKey,
          nameController: TextEditingController(text: 'Dr. Ananya Nair'),
          cityController: TextEditingController(text: 'Mumbai'),
          qualificationController: TextEditingController(text: 'MBBS, MD, DM'),
          clinicNameController: TextEditingController(text: 'Nair Care Clinic'),
          clinicAddressController: TextEditingController(text: 'Linking Road, Bandra West'),
          stateController: TextEditingController(text: 'Maharashtra'),
          pincodeController: TextEditingController(text: '400050'),
          experienceController: TextEditingController(text: '14'),
          selectedSpecialty: 'Cardiology',
          selectedLanguages: const {'English', 'Hindi', 'Marathi'},
          selectedLatitude: 19.0607,
          selectedLongitude: 72.8362,
        ),
      );
      await tester.pumpAndSettle();

      expect(formKey.currentState!.validate(), isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
