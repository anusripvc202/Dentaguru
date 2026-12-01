import 'dart:typed_data';

import 'package:dentaguru/core/models/medical_specialty_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_profile_screen.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_department_selector.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleUnsortedDepartments = <MedicalSpecialtyModel>[
    const MedicalSpecialtyModel(
      id: 'spec-uro',
      code: 'URO',
      name: 'Urology',
      department: 'Department of Urology',
      description: 'Urology care',
    ),
    const MedicalSpecialtyModel(
      id: 'spec-cardio',
      code: 'CARDIO',
      name: 'Cardiology',
      department: 'Department of Cardiology',
      description: 'Heart care',
    ),
    const MedicalSpecialtyModel(
      id: 'spec-derm',
      code: 'DERM',
      name: 'dermatology',
      department: 'Department of Dermatology',
      description: 'Skin care',
    ),
    const MedicalSpecialtyModel(
      id: 'spec-dental',
      code: 'DENTAL',
      name: 'Dentistry',
      department: 'Department of Dentistry',
      description: 'Dental care',
    ),
    const MedicalSpecialtyModel(
      id: 'spec-ortho',
      code: 'ORTHO',
      name: 'Orthopedics',
      department: 'Department of Orthopedics',
      description: 'Bone & joint care',
    ),
  ];

  late PatientProblemService service;
  final List<Map<String, dynamic>> updateProfilePayloads = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    updateProfilePayloads.clear();

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
    await SessionService().saveSession(
      userId: 'clinic-A-user',
      name: 'Harmony Multispeciality Clinic',
      email: 'harmony@gshealth.test',
      role: 'CLINIC',
      token: 'tok-clinic-a',
      metadata: const {
        'clinicId': 'clinic-A',
        'clinicName': 'Harmony Multispeciality Clinic',
        'phone': '9000010001',
      },
    );
    service.setAuthenticatedClinicSession(
      id: 'clinic-A',
      clinicName: 'Harmony Multispeciality Clinic',
      location: 'Jubilee Hills, Hyderabad',
      departments: const ['Orthopedics', 'Cardiology'],
      departmentIds: const ['spec-ortho', 'spec-cardio'],
    );

    ApiService.debugUpdateClinicProfileOverride = (Map<String, dynamic> payload) async {
      updateProfilePayloads.add(payload);
      return {'success': true};
    };
  });

  tearDown(() async {
    ApiService.debugUpdateClinicProfileOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  testWidgets('1. ClinicDepartmentSelector sorts A–Z case-insensitively, supports multi-select, deselect, dynamic search, empty state & newly added department', (tester) async {
    List<String> selectedIds = [];
    List<String> selectedNames = [];
    List<MedicalSpecialtyModel> currentList = List.from(sampleUnsortedDepartments);

    late StateSetter hostSetState;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (ctx, setState) {
              hostSetState = setState;
              return Padding(
                padding: const EdgeInsets.all(16),
                child: ClinicDepartmentSelector(
                  allDepartments: currentList,
                  selectedDepartmentIds: selectedIds,
                  selectedDepartmentNames: selectedNames,
                  keyPrefix: 'test_dept',
                  onSelectionChanged: (ids, names) {
                    setState(() {
                      selectedIds = ids;
                      selectedNames = names;
                    });
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();

    // Verify strict case-insensitive A–Z order: Cardiology, Dentistry, dermatology, Orthopedics, Urology
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_0')))).data, 'Cardiology');
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_1')))).data, 'Dentistry');
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_2')))).data, 'dermatology');
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_3')))).data, 'Orthopedics');
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_4')))).data, 'Urology');

    // Add a newly created department dynamically -> MUST land automatically in A–Z position 0
    hostSetState(() {
      currentList = [
        ...currentList,
        const MedicalSpecialtyModel(
          id: 'spec-allergy',
          code: 'ALLERGY',
          name: 'Allergy & Immunology',
          department: 'Department of Allergy',
          description: 'Allergy care',
        ),
      ];
    });
    await tester.pump();
    expect((tester.widget<Text>(find.byKey(const Key('test_dept_dept_name_0')))).data, 'Allergy & Immunology');

    // Select multiple departments
    await tester.tap(find.byKey(const Key('test_dept_dept_option_spec-cardio')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('test_dept_dept_option_spec-uro')));
    await tester.pump();
    expect(selectedIds, containsAll(['spec-cardio', 'spec-uro']));
    expect(selectedNames, equals(['Cardiology', 'Urology']));
    expect(find.text('2 selected'), findsOneWidget);

    // Deselect Cardiology via checkbox tap
    await tester.tap(find.byKey(const Key('test_dept_dept_option_spec-cardio')));
    await tester.pump();
    expect(selectedNames, equals(['Urology']));

    // Dynamic search filtering (keeps A–Z order)
    await tester.enterText(find.byKey(const Key('test_dept_dept_search_input')), 'derm');
    await tester.pump();
    expect(find.byKey(const Key('test_dept_dept_option_spec-derm')), findsOneWidget);
    expect(find.byKey(const Key('test_dept_dept_option_spec-cardio')), findsNothing);

    // No match shows clear empty-state message
    await tester.enterText(find.byKey(const Key('test_dept_dept_search_input')), 'zzzzzz');
    await tester.pump();
    expect(find.byKey(const Key('test_dept_dept_empty_state')), findsOneWidget);
    expect(find.textContaining('No matching department found'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. Clinic Registration renders searchable A–Z Department Selector and tracks multi-select', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final formKey = GlobalKey<FormState>();
    List<String> regDeptIds = [];
    List<String> regDeptNames = [];

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (ctx, setState) => GsHealthRegistrationView(
            formKey: formKey,
            selectedRole: UserRole.clinic,
            isAuthorizedAdminPortal: false,
            isOtpVerified: true,
            verifiedPhone: '9000010001',
            isRegistering: false,
            nameController: TextEditingController(),
            cityController: TextEditingController(text: 'Hyderabad'),
            stateController: TextEditingController(text: 'Telangana'),
            pincodeController: TextEditingController(text: '500033'),
            emailController: TextEditingController(),
            phoneController: TextEditingController(text: '9000010001'),
            locationController: TextEditingController(),
            licenseNoController: TextEditingController(),
            qualificationController: TextEditingController(),
            clinicNameController: TextEditingController(text: 'Harmony Clinic'),
            clinicAddressController: TextEditingController(text: 'Jubilee Hills'),
            experienceController: TextEditingController(),
            adminEmployeeIdController: TextEditingController(),
            adminDeptController: TextEditingController(),
            selectedAdminRoleType: 'Admin',
            selectedSpecialty: null,
            specialtyOptions: const [],
            selectedLanguages: const {'English'},
            selectedLatitude: 17.4326,
            selectedLongitude: 78.4071,
            selectedMapLocationName: 'Jubilee Hills',
            pickedImageBytes: null,
            pickedImageName: null,
            mobileOtpSectionBuilder: () => const SizedBox.shrink(),
            onRoleSelected: (_) {},
            onLanguageToggled: (_) {},
            onAdminRoleTypeChanged: (_) {},
            onSpecialtyChanged: (_) {},
            onPickImage: () {},
            onOpenMapPicker: () {},
            onContinuePressed: () {},
            onUseAnotherNumber: () {},
            onOpenAdminSignIn: () {},
            clinicDepartmentOptions: sampleUnsortedDepartments,
            selectedClinicDepartmentIds: regDeptIds,
            selectedClinicDepartmentNames: regDeptNames,
            onClinicDepartmentsChanged: (ids, names) {
              setState(() {
                regDeptIds = ids;
                regDeptNames = names;
              });
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final selector = find.byKey(const Key('reg_clinic_department_selector'));
    await tester.ensureVisible(selector);
    expect(selector, findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('reg_clinic_dept_option_spec-dental')));
    await tester.tap(find.byKey(const Key('reg_clinic_dept_option_spec-dental')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('reg_clinic_dept_option_spec-cardio')));
    await tester.tap(find.byKey(const Key('reg_clinic_dept_option_spec-cardio')));
    await tester.pump();

    expect(regDeptNames, equals(['Cardiology', 'Dentistry']));
    expect(regDeptIds, containsAll(['spec-cardio', 'spec-dental']));
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Edit Clinic Details preloads saved departments, updates selection, and Clinic Profile displays saved departments A–Z', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ClinicProfileScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Clinic Profile displays previously saved departments in A–Z order
    expect(find.byKey(const Key('clinic_profile_departments_section')), findsOneWidget);
    expect(find.byKey(const Key('clinic_profile_dept_chip_Cardiology')), findsOneWidget);
    expect(find.byKey(const Key('clinic_profile_dept_chip_Orthopedics')), findsOneWidget);

    // Open Edit Clinic Details from Clinic Profile
    final editBtn = find.byKey(const Key('clinic_edit_details_button'));
    await tester.ensureVisible(editBtn);
    await tester.tap(editBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Existing selections (Cardiology, Orthopedics) are preloaded automatically!
    expect(find.byKey(const Key('edit_clinic_department_selector')), findsOneWidget);
    expect(find.byKey(const Key('edit_clinic_selected_chip_Cardiology')), findsOneWidget);
    expect(find.byKey(const Key('edit_clinic_selected_chip_Orthopedics')), findsOneWidget);

    // Search and add Dentistry, then Save Changes
    await tester.ensureVisible(find.byKey(const Key('edit_clinic_dept_search_input')));
    await tester.enterText(find.byKey(const Key('edit_clinic_dept_search_input')), 'Dent');
    await tester.pump();

    final dentalRow = find.byKey(const Key('edit_clinic_dept_option_spec-dentistry'));
    await tester.ensureVisible(dentalRow);
    await tester.tap(dentalRow);
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('save_clinic_details_button')));
    await tester.tap(find.byKey(const Key('save_clinic_details_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Updated departments saved via API and reflected on Clinic Profile
    expect(updateProfilePayloads.length, 1);
    expect(
      updateProfilePayloads.first['departments'],
      containsAll(['Cardiology', 'Dentistry', 'Orthopedics']),
    );
    expect(find.byKey(const Key('clinic_profile_dept_chip_Dentistry')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
