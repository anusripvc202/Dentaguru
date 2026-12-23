import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('Referral specialization display (no default Cardiology)', () {
    test('Displays actual Cardiology specialization', () {
      final ref = PatientReferral.fromJson({
        'id': 'r1',
        'referredPatientName': 'Patient A',
        'referredPatientMobile': '9876543210',
        'doctorName': 'Dr. Heart',
        'doctorSpecialty': 'Cardiology',
        'requiredSpecialist': 'Cardiology',
        'status': 'Pending',
      });
      expect(ref.displayDoctorSpecialty, 'Cardiology');
    });

    test('Displays actual Dermatology specialization', () {
      final ref = PatientReferral.fromJson({
        'id': 'r2',
        'referredPatientName': 'Patient B',
        'referredPatientMobile': '9876543210',
        'doctorName': 'Dr. Skin',
        'doctorSpecialty': 'Dermatology',
        'requiredSpecialist': 'Dermatology',
        'status': 'Pending',
      });
      expect(ref.displayDoctorSpecialty, 'Dermatology');
    });

    test('Displays actual other specialization (Neurology)', () {
      final ref = PatientReferral.fromJson({
        'id': 'r3',
        'referredPatientName': 'Patient C',
        'referredPatientMobile': '9876543210',
        'doctorName': 'Dr. Brain',
        'doctorSpecialty': 'Neurology',
        'status': 'Pending',
      });
      expect(ref.displayDoctorSpecialty, 'Neurology');
    });

    test('Legacy doctor with missing/blank specialization displays "Specialization not available" (NEVER Cardiology)', () {
      for (final raw in ['', null, 'null', 'Not Available', 'Specialist Consultation']) {
        final ref = PatientReferral.fromJson({
          'id': 'r-legacy',
          'referredPatientName': 'Patient L',
          'referredPatientMobile': '9876543210',
          'doctorName': 'Dr. Legacy',
          'doctorSpecialty': raw,
          'requiredSpecialist': raw,
          'status': 'Pending',
        });
        expect(ref.displayDoctorSpecialty, 'Specialization not available');
        expect(ref.displayDoctorSpecialty, isNot('Cardiology'));
      }
    });
  });

  group('Doctor registration mandatory specialization validation', () {
    testWidgets('Shows exact validation error and highlights field when specialization is empty', (tester) async {
      final formKey = GlobalKey<FormState>();
      String? selectedSpec;

      await tester.pumpWidget(
        MaterialApp(
          home: GsHealthRegistrationView(
            formKey: formKey,
            selectedRole: UserRole.dentist,
            isAuthorizedAdminPortal: false,
            isOtpVerified: true,
            verifiedPhone: '9876543210',
            isRegistering: false,
            nameController: TextEditingController(text: 'Dr. Test'),
            cityController: TextEditingController(text: 'Hyderabad'),
            districtController: TextEditingController(text: 'Hyderabad'),
            stateController: TextEditingController(text: 'Telangana'),
            pincodeController: TextEditingController(text: '500100'),
            emailController: TextEditingController(text: 'dr@example.com'),
            phoneController: TextEditingController(text: '9876543210'),
            locationController: TextEditingController(text: 'Kompally'),
            licenseNoController: TextEditingController(text: 'LIC123'),
            qualificationController: TextEditingController(text: 'MBBS, MD'),
            clinicNameController: TextEditingController(),
            clinicAddressController: TextEditingController(),
            experienceController: TextEditingController(text: '5'),
            adminEmployeeIdController: TextEditingController(),
            adminDeptController: TextEditingController(),
            selectedAdminRoleType: 'Admin',
            selectedSpecialty: selectedSpec,
            specialtyOptions: const ['Cardiology', 'Dermatology', 'General Medicine'],
            selectedLanguages: const {'English'},
            selectedLatitude: null,
            selectedLongitude: null,
            selectedMapLocationName: null,
            pickedImageBytes: null,
            pickedImageName: null,
            onRoleSelected: (_) {},
            onLanguageToggled: (_) {},
            onAdminRoleTypeChanged: (_) {},
            onSpecialtyChanged: (val) => selectedSpec = val,
            onPickImage: () {},
            onOpenMapPicker: () {},
            onContinuePressed: () {},
            onUseAnotherNumber: () {},
            onOpenAdminSignIn: () {},
            mobileOtpSectionBuilder: () => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();

      // Trigger form validation without picking specialization
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();

      expect(find.byKey(const Key('reg_specialty_error')), findsOneWidget);
      expect(find.text('Please select your specialization.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
