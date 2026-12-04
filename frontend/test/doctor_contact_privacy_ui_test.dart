import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/widgets/doctor_contact_numbers_section.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('1. DoctorContactNumbersSection supports two numbers, same-number toggle, validation & zero overflow on 320px screen', (tester) async {
    final personalCtrl = TextEditingController();
    final clinicCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String personalCc = '+91';
    String clinicCc = '+91';
    bool useSame = false;

    for (final size in const [Size(320, 640), Size(390, 844)]) {
      personalCtrl.clear();
      clinicCtrl.clear();
      useSame = false;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final errors = <FlutterErrorDetails>[];
      final prevHandler = FlutterError.onError;
      FlutterError.onError = (d) => errors.add(d);

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(size.width <= 320 ? 1.15 : 1.0),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return Form(
                        key: formKey,
                        child: DoctorContactNumbersSection(
                          keyPrefix: 'test',
                          personalPhoneController: personalCtrl,
                          clinicPhoneController: clinicCtrl,
                          personalCountryCode: personalCc,
                          clinicCountryCode: clinicCc,
                          useSameContactNumber: useSame,
                          onPersonalCountryCodeChanged: (cc) => setState(() => personalCc = cc),
                          onClinicCountryCodeChanged: (cc) => setState(() => clinicCc = cc),
                          onUseSameChanged: (v) => setState(() {
                            useSame = v;
                            if (v) {
                              clinicCc = personalCc;
                              clinicCtrl.text = personalCtrl.text;
                            }
                          }),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      } finally {
        FlutterError.onError = prevHandler;
      }

      final overflowErrors = errors
          .where((e) => e.exceptionAsString().contains('RenderFlex overflowed'))
          .toList();
      expect(overflowErrors, isEmpty, reason: 'Overflow at $size: $overflowErrors');

      // Scenario 1: Two different numbers
      await tester.enterText(find.byKey(const Key('test_personal_phone_field')), '9876543210');
      await tester.enterText(find.byKey(const Key('test_clinic_phone_field')), '9123456780');
      await tester.pump();
      expect(formKey.currentState!.validate(), isTrue);
      expect(personalCtrl.text, '9876543210');
      expect(clinicCtrl.text, '9123456780');

      // Scenario 2: Same number checkbox copies personal -> clinic
      await tester.tap(find.byKey(const Key('test_same_contact_checkbox')));
      await tester.pump();
      expect(clinicCtrl.text, '9876543210');

      // Uncheck -> clinic editable independently again
      await tester.tap(find.byKey(const Key('test_same_contact_checkbox')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('test_clinic_phone_field')), '9222233333');
      await tester.pump();
      expect(clinicCtrl.text, '9222233333');
      expect(personalCtrl.text, '9876543210');

      // Invalid mobile number fails validation
      await tester.enterText(find.byKey(const Key('test_clinic_phone_field')), '12345');
      await tester.pump();
      expect(formKey.currentState!.validate(), isFalse);
    }
  });

  testWidgets('2. Patient DoctorProfileScreen NEVER shows personal phone and displays "Clinic Contact Number Not Available" when clinic number is missing', (tester) async {
    final docTwoNumbers = DoctorModel(
      id: 'd-1',
      name: 'Dr. Aarav Sharma',
      specialty: 'Cardiology',
      qualification: 'MD',
      experienceYears: 8,
      rating: 4.9,
      reviewCount: 12,
      clinicName: 'Heart Care Clinic',
      clinicAddress: '10 MG Road, Hyderabad',
      phone: '+91 9123456780',
      clinicPhone: '9123456780',
      clinicPhoneCountryCode: '+91',
      personalPhone: '9876543210',
      personalPhoneCountryCode: '+91',
      canViewPersonalPhone: true,
      email: 'aarav@test.local',
      status: 'Available',
      nextAvailableSlots: const [],
      consultationFee: '500',
    );

    // Patient view with two different numbers -> sees ONLY clinic phone (9123456780), NEVER personal phone (9876543210)
    await tester.pumpWidget(
      MaterialApp(
        home: DoctorProfileScreen(
          doctor: docTwoNumbers,
          isAdminView: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('9123456780'), findsOneWidget);
    expect(find.textContaining('9876543210'), findsNothing);
    expect(find.textContaining('Personal Contact Number'), findsNothing);

    // Admin view -> sees BOTH Clinic Contact Number and Personal Contact Number separately
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('admin_profile_view'),
        home: DoctorProfileScreen(
          doctor: docTwoNumbers,
          isAdminView: true,
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('9123456780'), findsOneWidget);
    expect(find.textContaining('9876543210'), findsOneWidget);
    expect(find.text('Personal Contact Number (Admin / GS Health Only)'), findsOneWidget);

    // Scenario 3: Clinic number missing -> Patient sees "Clinic Contact Number Not Available", NEVER personal phone fallback
    final docNoClinicPhone = DoctorModel(
      id: 'd-legacy',
      name: 'Dr. Chirag Legacy',
      specialty: 'General Dentistry',
      qualification: 'BDS',
      experienceYears: 5,
      rating: 4.8,
      reviewCount: 4,
      clinicName: 'Legacy Clinic',
      clinicAddress: '20 Park Street',
      phone: '',
      clinicPhone: '',
      personalPhone: '9777766666',
      personalPhoneCountryCode: '+91',
      email: 'chirag@test.local',
      status: 'Available',
      nextAvailableSlots: const [],
      consultationFee: '300',
    );

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('patient_legacy_view'),
        home: DoctorProfileScreen(
          doctor: docNoClinicPhone,
          isAdminView: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Clinic Contact Number Not Available'), findsOneWidget);
    expect(find.textContaining('9777766666'), findsNothing);
  });
}
