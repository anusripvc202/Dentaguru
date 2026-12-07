import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/constants/gs_health_brand_assets.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/core/widgets/denta_guru_logo.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_profile_screen.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final expectedLightLogoBytes = base64Decode(kGsHealthLogoBase64);
  final expectedDarkLogoBytes = base64Decode(kGsHealthLogoDarkBgBase64);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  group('GS Health Logo & Form Text Visibility (Light + Dark Mode + Multi-Device)', () {
    testWidgets('1. GsHealthLogo always uses light-surface (dark navy) logo on white headers even under OS Dark Mode', (tester) async {
      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(
              backgroundColor: Colors.white,
              body: Column(
                children: [
                  GsHealthLogo(key: Key('logo_on_white'), height: 64),
                  GsHealthLogo(key: Key('logo_on_dark'), height: 64, darkBg: true),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final lightSurfaceImg = tester.widget<Image>(
          find.descendant(
            of: find.byKey(const Key('logo_on_white')),
            matching: find.byType(Image),
          ),
        );
        expect(lightSurfaceImg.image, isA<MemoryImage>());
        expect(
          (lightSurfaceImg.image as MemoryImage).bytes,
          equals(expectedLightLogoBytes),
          reason: 'Logo on white surface must NEVER switch to white-letter darkBg PNG under OS dark mode',
        );

        final darkSurfaceImg = tester.widget<Image>(
          find.descendant(
            of: find.byKey(const Key('logo_on_dark')),
            matching: find.byType(Image),
          ),
        );
        expect(darkSurfaceImg.image, isA<MemoryImage>());
        expect(
          (darkSurfaceImg.image as MemoryImage).bytes,
          equals(expectedDarkLogoBytes),
        );
      }
    });

    testWidgets('2. Clinic Dashboard Header renders full dark-navy GS Health logo cleanly across small/large devices & dark mode', (tester) async {
      final sizes = <Size>[
        const Size(320, 640),
        const Size(390, 844),
        const Size(480, 960),
      ];

      for (final size in sizes) {
        tester.view.physicalSize = size * 2.0;
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                devicePixelRatio: 2.0,
                textScaler: const TextScaler.linear(1.25),
              ),
              child: Scaffold(
                backgroundColor: const Color(0xFFF8FAFC),
                body: GsHealthClinicHeader(
                  clinicName: 'GLS DENTAL LASER & IMPLANT CENTRE',
                  unreadNotifications: 0,
                  onNotifications: () {},
                  onProfile: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headerLogoImg = tester.widget<Image>(
          find.descendant(
            of: find.byType(GsHealthLogo),
            matching: find.byType(Image),
          ),
        );
        expect((headerLogoImg.image as MemoryImage).bytes, equals(expectedLightLogoBytes));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('3. Edit Doctor Profile text fields (person & email icons) keep dark readable text & labels even under Dark Mode', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = PatientProblemService();
      final doc = DoctorModel(
        id: 'doc-dark-mode-test',
        userId: 'user-doc-dark-mode-test',
        name: 'Dr. HPradeep',
        specialty: 'Cardiology',
        qualification: 'MBBS, MD',
        experienceYears: 9,
        rating: 4.8,
        reviewCount: 12,
        clinicName: 'GLS Dental Laser & Implant Centre',
        email: 'pradeep@gshealth.in',
        phone: '+919876543210',
        clinicPhone: '9876543210',
        status: 'Available',
        verificationStatus: 'VERIFIED',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
        languages: const ['English', 'Telugu'],
      );
      service.currentDoctor = doc;
      service.addTestDoctor(doc);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DoctorProfileScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const Key('doctor_profile_edit_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Edit Doctor Profile'), findsOneWidget);

      final nameEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('edit_doctor_name_field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(nameEditable.controller.text, 'Dr. HPradeep');
      expect(
        nameEditable.style.color,
        const Color(0xFF0F172A),
        reason: 'Doctor Name text must stay dark slate on light field even when app theme is dark',
      );

      final emailEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('edit_doctor_email_field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(emailEditable.controller.text, 'pradeep@gshealth.in');
      expect(emailEditable.style.color, const Color(0xFF0F172A));

      // Verify person & email prefix icons are present with dark navy contrast
      final personIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('edit_doctor_name_field')),
          matching: find.byIcon(Icons.person_outline_rounded),
        ),
      );
      expect(personIcon.color, AppTheme.gsNavy);

      final emailIcon = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const Key('edit_doctor_email_field')),
          matching: find.byIcon(Icons.email_outlined),
        ),
      );
      expect(emailIcon.color, AppTheme.gsNavy);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. Edit Clinic Profile & Edit Clinic Details keep dark readable text & labels under Dark Mode and small viewports', (tester) async {
      tester.view.physicalSize = const Size(340, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final service = PatientProblemService();
      final clinic = ClinicModel(
        id: 'clinic-dark-test-1',
        userId: 'clinic-user-dark-1',
        clinicName: 'GLS Dental Laser & Implant Centre',
        location: 'Banjara Hills, Hyderabad',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500034',
        phone: '+919000000100',
        email: 'clinic@gshealth.in',
      );
      service.setClinicsForTesting([clinic]);
      await SessionService().saveSession(
        token: 'tok-clinic-dark',
        role: 'Clinic',
        userId: 'clinic-user-dark-1',
        name: 'GLS Clinic Manager',
        email: 'clinic@gshealth.in',
        phone: '+919000000100',
        metadata: {'clinicId': clinic.id, 'clinicName': clinic.clinicName},
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const ClinicProfileScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Verify footer GS Health logo on ClinicProfileScreen stays dark-navy (light surface)
      final footerLogoImg = tester.widget<Image>(
        find.descendant(
          of: find.byType(GsHealthLogo),
          matching: find.byType(Image),
        ),
      );
      expect((footerLogoImg.image as MemoryImage).bytes, equals(expectedLightLogoBytes));

      // Open Edit Clinic Manager Profile modal
      await tester.tap(find.byKey(const Key('clinic_edit_profile_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final mgrNameEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('clinic_edit_name_input')),
          matching: find.byType(EditableText),
        ),
      );
      expect(mgrNameEditable.style.color, const Color(0xFF0F172A));

      final mgrPhoneEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('clinic_edit_phone_input')),
          matching: find.byType(EditableText),
        ),
      );
      expect(mgrPhoneEditable.style.color, const Color(0xFF0F172A));
      expect(tester.takeException(), isNull);

      // Dismiss manager edit modal & test Edit Clinic Details sheet directly under darkTheme
      Navigator.of(tester.element(find.byKey(const Key('clinic_edit_name_input')))).pop();
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_edit_clinic_details_btn'),
                onPressed: () => showEditClinicDetailsSheet(
                  context: ctx,
                  clinicId: clinic.id,
                  initialName: clinic.clinicName,
                  initialLocation: clinic.location,
                  initialCity: clinic.city,
                  initialState: clinic.state,
                  initialPincode: clinic.pincode,
                  initialCoverUrl: '',
                  onSave: ({
                    required String name,
                    required String location,
                    required String coverUrl,
                    coverBytes,
                    bool removeCoverPhoto = false,
                    List<String> departmentIds = const [],
                    List<String> departmentNames = const [],
                  }) async {},
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('open_edit_clinic_details_btn')));
      await tester.pumpAndSettle();

      final clinicNameEditable = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('edit_clinic_name_field')),
          matching: find.byType(EditableText),
        ),
      );
      expect(clinicNameEditable.controller.text, clinic.clinicName);
      expect(clinicNameEditable.style.color, const Color(0xFF0F172A));
      expect(tester.takeException(), isNull);
    });
  });
}
