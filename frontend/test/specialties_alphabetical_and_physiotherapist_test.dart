import 'package:dentaguru/core/models/medical_specialty_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Speciality List — Case-Insensitive A–Z Ordering & Physiotherapist Support', () {
    test('1. Masterdata defaultSpecialties & buildCanonicalDoctorSpecialties are sorted A–Z (case-insensitive), have no duplicates, and place Physiotherapist under P', () {
      // Check defaultSpecialties
      final defaultNames = MedicalSpecialtyModel.defaultSpecialties.map((s) => s.name).toList();
      final sortedDefaults = [...defaultNames]
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      expect(defaultNames, equals(sortedDefaults));
      expect(defaultNames.map((n) => n.toLowerCase()).toSet().length, equals(defaultNames.length));
      expect(defaultNames, contains('Physiotherapist'));
      expect(defaultNames.indexOf('Pediatrics'), lessThan(defaultNames.indexOf('Physiotherapist')));
      expect(defaultNames.indexOf('Physiotherapist'), lessThan(defaultNames.indexOf('Psychiatry')));

      // Check canonical doctor registration list (medical + dental sub-specialties)
      final canonical = MedicalSpecialtyModel.buildCanonicalDoctorSpecialties(
        sortKeyBuilder: gsSpecialtyDisplayLabel,
      );
      final displayLabels = canonical.map(gsSpecialtyDisplayLabel).toList();
      final sortedDisplayLabels = [...displayLabels]
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      expect(displayLabels, equals(sortedDisplayLabels));
      expect(canonical.map((n) => n.toLowerCase()).toSet().length, equals(canonical.length));

      // Verify Physiotherapist sits strictly under P between Periodontics and Prosthodontics/Psychiatry
      final periodIdx = canonical.indexOf('Periodontics');
      final physioIdx = canonical.indexOf('Physiotherapist');
      final prosthoIdx = canonical.indexOf('Prosthodontics');
      final psychIdx = canonical.indexOf('Psychiatry');
      expect(periodIdx, greaterThan(-1));
      expect(physioIdx, greaterThan(periodIdx));
      expect(physioIdx, lessThan(prosthoIdx));
      expect(prosthoIdx, lessThan(psychIdx));

      // Case-insensitive sort + deduplication + pinFirst('All')
      final mixed = MedicalSpecialtyModel.sortSpecialtiesAlphabetically(
        const ['urology', 'Cardiology', 'physiotherapist', 'All', 'CARDIOLOGY', 'allergy'],
        pinFirst: 'All',
      );
      expect(mixed, equals(['All', 'allergy', 'Cardiology', 'physiotherapist', 'urology']));

      // Specialty matching & default qualification for Physiotherapist
      expect(MedicalSpecialtyModel.matchesSpecialtyFilter('Physiotherapist', 'Physiotherapist'), isTrue);
      expect(MedicalSpecialtyModel.matchesSpecialtyFilter('Physiotherapist', 'Physiotherapy'), isTrue);
      expect(MedicalSpecialtyModel.matchesSpecialtyFilter('Cardiology', 'Physiotherapist'), isFalse);
      expect(
        MedicalSpecialtyModel.getDefaultQualificationForSpecialty('Physiotherapist'),
        equals('BPT, MPT (Physiotherapy)'),
      );
    });

    testWidgets('2. Doctor Registration Form renders all specialities automatically in A–Z order and allows selecting Physiotherapist', (tester) async {
      tester.view.physicalSize = const Size(430, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final formKey = GlobalKey<FormState>();
      String? selectedSpecialty;

      // Intentionally pass an unsorted list (with mixed case + Physiotherapist) to confirm automatic A–Z sorting
      final unsortedInput = <String>[
        'Urology',
        'Cardiology',
        'Physiotherapist',
        'pediatrics',
        'General Medicine',
        'Dermatology',
        'Psychiatry',
      ];

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return MaterialApp(
              home: GsHealthRegistrationView(
                formKey: formKey,
                selectedRole: UserRole.dentist,
                selectedAdminRoleType: 'Admin',
                isAuthorizedAdminPortal: false,
                isOtpVerified: true,
                verifiedPhone: '9876543210',
                isRegistering: false,
                nameController: TextEditingController(text: 'Dr. Anjali Physio'),
                cityController: TextEditingController(text: 'Hyderabad'),
                stateController: TextEditingController(),
                pincodeController: TextEditingController(),
                emailController: TextEditingController(),
                phoneController: TextEditingController(text: '9876543210'),
                locationController: TextEditingController(),
                licenseNoController: TextEditingController(),
                qualificationController: TextEditingController(text: 'BPT, MPT'),
                clinicNameController: TextEditingController(),
                clinicAddressController: TextEditingController(),
                experienceController: TextEditingController(),
                adminEmployeeIdController: TextEditingController(),
                adminDeptController: TextEditingController(),
                selectedSpecialty: selectedSpecialty,
                specialtyOptions: unsortedInput,
                selectedLanguages: const {'English'},
                selectedLatitude: null,
                selectedLongitude: null,
                selectedMapLocationName: null,
                mapLocationErrorText: null,
                pickedImageBytes: null,
                pickedImageName: null,
                mobileOtpSectionBuilder: () => const SizedBox.shrink(),
                onRoleSelected: (_) {},
                onLanguageToggled: (_) {},
                onAdminRoleTypeChanged: (_) {},
                onSpecialtyChanged: (val) => setState(() => selectedSpecialty = val),
                onPickImage: () {},
                onOpenMapPicker: () {},
                onContinuePressed: () {},
                onUseAnotherNumber: () {},
                onOpenAdminSignIn: () {},
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      // Confirm chips appear strictly left-to-right in A–Z order
      final expectedOrder = [
        'Cardiology',
        'Dermatology',
        'General Medicine',
        'pediatrics',
        'Physiotherapist',
        'Psychiatry',
        'Urology',
      ];
      double prevX = -double.infinity;
      for (final spec in expectedOrder) {
        final chipFinder = find.byKey(Key('reg_specialty_chip_$spec'));
        expect(chipFinder, findsOneWidget);
        final rect = tester.getRect(chipFinder);
        expect(rect.left, greaterThan(prevX), reason: '$spec should appear after previous specialty in A–Z order');
        prevX = rect.left;
      }

      // Select Physiotherapist and validate form
      await tester.ensureVisible(find.byKey(const Key('reg_specialty_chip_Physiotherapist')));
      await tester.tap(find.byKey(const Key('reg_specialty_chip_Physiotherapist')));
      await tester.pumpAndSettle();

      expect(selectedSpecialty, equals('Physiotherapist'));
      expect(formKey.currentState!.validate(), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('3. FindDoctorsScreen displays A–Z speciality filters with Physiotherapist and filters Physiotherapist doctors accurately', (tester) async {
      tester.view.physicalSize = const Size(1280, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      service.setDoctorsForTesting([
        DoctorModel(
          id: 'doc-physio-test-1',
          userId: 'user-physio-test-1',
          name: 'Dr. Kavya Rehab',
          specialty: 'Physiotherapist',
          qualification: 'BPT, MPT (Physiotherapy)',
          experienceYears: 7,
          rating: 4.8,
          reviewCount: 18,
          clinicName: 'Active Motion Physio Clinic',
          city: 'Hyderabad',
          state: 'Telangana',
          pincode: '500081',
          phone: '9876500111',
          email: 'kavya.rehab@gshealth.test',
          status: 'Available',
          nextAvailableSlots: const ['10:00 AM'],
          consultationFee: '₹500',
          verificationStatus: 'APPROVED',
        ),
        DoctorModel(
          id: 'doc-cardio-test-1',
          userId: 'user-cardio-test-1',
          name: 'Dr. Rajesh Heart',
          specialty: 'Cardiology',
          qualification: 'MBBS, MD, DM',
          experienceYears: 12,
          rating: 4.9,
          reviewCount: 35,
          clinicName: 'Metro Heart Care',
          city: 'Hyderabad',
          state: 'Telangana',
          pincode: '500081',
          phone: '9876500222',
          email: 'rajesh.heart@gshealth.test',
          status: 'Available',
          nextAvailableSlots: const ['11:00 AM'],
          consultationFee: '₹800',
          verificationStatus: 'APPROVED',
        ),
      ]);

      await tester.pumpWidget(
        const MaterialApp(
          home: FindDoctorsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Physiotherapist filter chip is present and selectable
      final physioChip = find.text('Physiotherapist');
      expect(physioChip, findsWidgets);

      await tester.ensureVisible(physioChip.first);
      await tester.tap(physioChip.first);
      await tester.pumpAndSettle();

      // Only the Physiotherapist doctor is displayed
      expect(find.textContaining('Dr. Kavya Rehab'), findsOneWidget);
      expect(find.textContaining('Dr. Rajesh Heart'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Edit Doctor Profile uses the unified A–Z speciality dropdown including Physiotherapist while preserving existing saved speciality', (tester) async {
      tester.view.physicalSize = const Size(1080, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final service = PatientProblemService();
      final existingDoc = DoctorModel(
        id: 'doc-edit-spec-1',
        userId: 'user-edit-spec-1',
        name: 'Dr. Existing Specialist',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD',
        experienceYears: 9,
        rating: 4.8,
        reviewCount: 20,
        clinicName: 'City Heart Clinic',
        city: 'Hyderabad',
        phone: '9876543210',
        email: 'existing.spec@gshealth.test',
        status: 'Available',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹600',
        verificationStatus: 'APPROVED',
      );
      service.setDoctorsForTesting([existingDoc]);
      service.currentDoctor = existingDoc;

      await tester.pumpWidget(
        const MaterialApp(
          home: DoctorProfileScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Professional Profile sheet
      final editBtn = find.textContaining('Edit');
      expect(editBtn, findsWidgets);
      await tester.ensureVisible(editBtn.first);
      await tester.tap(editBtn.first);
      await tester.pumpAndSettle();

      final dropdownFinder = find.byKey(const Key('edit_doctor_specialty_field'));
      expect(dropdownFinder, findsOneWidget);
      final innerDropdown = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: dropdownFinder,
          matching: find.byType(DropdownButton<String>),
        ),
      );
      expect(innerDropdown.value, equals('Cardiology'));
      final itemValues = (innerDropdown.items ?? const <DropdownMenuItem<String>>[])
          .map((item) => item.value ?? '')
          .where((v) => v.isNotEmpty)
          .toList();
      final sortedItemValues = [...itemValues]
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      expect(itemValues, equals(sortedItemValues));
      expect(itemValues, contains('Physiotherapist'));
      expect(tester.takeException(), isNull);
    });
  });
}
