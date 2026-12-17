import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Clinic Registration Form enforces mandatory Clinic Name, City, and 6-digit numeric Pincode with red asterisks and live error clearing',
    (WidgetTester tester) async {
      final formKey = GlobalKey<FormState>();
      final nameCtrl = TextEditingController();
      final cityCtrl = TextEditingController();
      final districtCtrl = TextEditingController();
      final stateCtrl = TextEditingController(text: 'Telangana');
      final pincodeCtrl = TextEditingController();
      final emailCtrl = TextEditingController();
      final phoneCtrl = TextEditingController(text: '9876543210');
      final locationCtrl = TextEditingController();
      final licenseCtrl = TextEditingController();
      final qualCtrl = TextEditingController();
      final clinicNameCtrl = TextEditingController();
      final clinicAddressCtrl = TextEditingController(text: 'Main Road, Hanumakonda');
      final expCtrl = TextEditingController();
      final adminEmpCtrl = TextEditingController();
      final adminDeptCtrl = TextEditingController();
      bool submitCalled = false;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: GsHealthRegistrationView(
                formKey: formKey,
                selectedRole: UserRole.clinic,
                isAuthorizedAdminPortal: false,
                isOtpVerified: true,
                verifiedPhone: '9876543210',
                isRegistering: false,
                nameController: nameCtrl,
                cityController: cityCtrl,
                districtController: districtCtrl,
                stateController: stateCtrl,
                pincodeController: pincodeCtrl,
                emailController: emailCtrl,
                phoneController: phoneCtrl,
                locationController: locationCtrl,
                licenseNoController: licenseCtrl,
                qualificationController: qualCtrl,
                clinicNameController: clinicNameCtrl,
                clinicAddressController: clinicAddressCtrl,
                experienceController: expCtrl,
                adminEmployeeIdController: adminEmpCtrl,
                adminDeptController: adminDeptCtrl,
                selectedAdminRoleType: 'Main Admin',
                selectedSpecialty: null,
                specialtyOptions: const [],
                selectedLanguages: const <String>{},
                selectedLatitude: 17.9991,
                selectedLongitude: 79.5603,
                selectedMapLocationName: 'Hanumakonda',
                pickedImageBytes: null,
                pickedImageName: null,
                mobileOtpSectionBuilder: () => const SizedBox.shrink(),
                onRoleSelected: (_) {},
                onAdminRoleTypeChanged: (_) {},
                onSpecialtyChanged: (_) {},
                onLanguageToggled: (_) {},
                onOpenMapPicker: () {},
                onPickImage: () {},
                onUseAnotherNumber: () {},
                onContinuePressed: () => submitCalled = true,
                onOpenAdminSignIn: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify red asterisks exist on CLINIC NAME, CITY, and PINCODE labels
      final richTexts = tester.widgetList<Text>(find.byType(Text)).where((t) {
        final span = t.textSpan;
        if (span is! TextSpan) return false;
        final label = span.text ?? '';
        final hasRedStar = (span.children ?? const []).any(
          (c) => c is TextSpan && (c.text ?? '').contains('*') && c.style?.color == AppTheme.gsRed,
        );
        return hasRedStar && (label == 'CLINIC NAME' || label == 'CITY' || label == 'PINCODE');
      }).toList();
      expect(richTexts.length, 3);

      // 2. Empty / whitespace values fail validation with exact field-specific messages
      await tester.enterText(find.byKey(const Key('reg_clinic_name_field')), '   ');
      await tester.enterText(find.byKey(const Key('reg_city_field')), '   ');
      await tester.enterText(find.byKey(const Key('reg_pincode_field')), '');
      await tester.pumpAndSettle();

      expect(formKey.currentState!.validate(), isFalse);
      await tester.pumpAndSettle();
      expect(submitCalled, isFalse);
      expect(find.text('Clinic name is required.'), findsOneWidget);
      expect(find.text('City is required.'), findsOneWidget);
      expect(find.text('Pincode is required.'), findsOneWidget);

      // 3. Pincode rejects non-numeric input and < 6 digits
      await tester.enterText(find.byKey(const Key('reg_pincode_field')), '50AB6');
      await tester.pumpAndSettle();
      expect(pincodeCtrl.text, '506'); // digitsOnly formatter strips letters
      expect(find.text('Please enter a valid 6-digit pincode.'), findsOneWidget);

      // 4. Entering valid values clears all three validation errors automatically
      await tester.enterText(find.byKey(const Key('reg_clinic_name_field')), '  Smile Care Clinic  ');
      await tester.enterText(find.byKey(const Key('reg_city_field')), '  Warangal  ');
      await tester.enterText(find.byKey(const Key('reg_pincode_field')), '506001');
      await tester.pumpAndSettle();

      expect(find.text('Clinic name is required.'), findsNothing);
      expect(find.text('City is required.'), findsNothing);
      expect(find.text('Pincode is required.'), findsNothing);
      expect(find.text('Please enter a valid 6-digit pincode.'), findsNothing);
      expect(formKey.currentState!.validate(), isTrue);
    },
  );
}
