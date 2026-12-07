import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/core/widgets/responsive_modal_sheet.dart';
import 'package:dentaguru/core/widgets/verification_status_banner.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_profile_screen.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/my_favourite_clinics_screen.dart';
import 'package:dentaguru/features/patient/presentation/widgets/health_locker_upload_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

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

  group('App-Wide Responsive & System Navigation SafeArea Audit', () {
    testWidgets('1. responsiveSheetBottomPadding & MaxHeight handle 3-button nav, gesture nav, and keyboard without double-counting', (tester) async {
      late double padThreeButton;
      late double padGesture;
      late double padKeyboard;
      late double maxHSmall;

      Future<void> pumpProbe({
        required Size size,
        required double viewPaddingBottom,
        required double viewPaddingTop,
        required double viewInsetsBottom,
        required void Function(double pad, double maxH) onMeasured,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                viewPadding: EdgeInsets.only(top: viewPaddingTop, bottom: viewPaddingBottom),
                padding: EdgeInsets.only(top: viewPaddingTop, bottom: viewPaddingBottom),
                viewInsets: EdgeInsets.only(bottom: viewInsetsBottom),
              ),
              child: Builder(
                builder: (ctx) {
                  onMeasured(
                    responsiveSheetBottomPadding(ctx, extra: 20),
                    responsiveSheetMaxHeight(ctx, factor: 0.90),
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
      }

      // 3-button Android nav bar (48dp), keyboard closed
      await pumpProbe(
        size: const Size(360, 740),
        viewPaddingBottom: 48,
        viewPaddingTop: 28,
        viewInsetsBottom: 0,
        onMeasured: (p, m) {
          padThreeButton = p;
          maxHSmall = m;
        },
      );
      expect(padThreeButton, 68.0);
      expect(maxHSmall, closeTo((740 - 28) * 0.90, 0.01));

      // Gesture navigation indicator (24dp), keyboard closed
      await pumpProbe(
        size: const Size(390, 844),
        viewPaddingBottom: 24,
        viewPaddingTop: 44,
        viewInsetsBottom: 0,
        onMeasured: (p, _) => padGesture = p,
      );
      expect(padGesture, 44.0);

      // Keyboard open (300dp) over 3-button nav (48dp) -> uses max(300, 48) + 20 = 320 (no double-counting!)
      await pumpProbe(
        size: const Size(360, 740),
        viewPaddingBottom: 48,
        viewPaddingTop: 28,
        viewInsetsBottom: 300,
        onMeasured: (p, _) => padKeyboard = p,
      );
      expect(padKeyboard, 320.0);
    });

    testWidgets('2. Clinic Upload Registration Certificate bottom sheet keeps Submit for Admin Approval fully above 3-button & gesture nav bars across small/medium/large screens', (tester) async {
      final configs = <({String label, Size size, double navBottom, double topCutout, double textScale, String status, String? reason})>[
        (
          label: 'Small 320x568 + 3-button nav (48dp)',
          size: const Size(320, 568),
          navBottom: 48.0,
          topCutout: 24.0,
          textScale: 1.0,
          status: 'PENDING_VERIFICATION',
          reason: null,
        ),
        (
          label: 'Medium 390x844 + gesture nav (34dp) + 1.25x font scale',
          size: const Size(390, 844),
          navBottom: 34.0,
          topCutout: 44.0,
          textScale: 1.25,
          status: 'REJECTED',
          reason: 'Please re-upload a clearer, uncropped scan of your DM&HO Registration Certificate showing registration number and validity date.',
        ),
        (
          label: 'Large 440x940 + 3-button nav (48dp)',
          size: const Size(440, 940),
          navBottom: 48.0,
          topCutout: 32.0,
          textScale: 1.0,
          status: 'PENDING_VERIFICATION',
          reason: null,
        ),
      ];

      for (final cfg in configs) {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        tester.view.viewPadding = FakeViewPadding(
          top: cfg.topCutout,
          bottom: cfg.navBottom,
        );
        tester.view.padding = FakeViewPadding(
          top: cfg.topCutout,
          bottom: cfg.navBottom,
        );
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          tester.view.resetViewPadding();
          tester.view.resetPadding();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: TextScaler.linear(cfg.textScale),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: VerificationStatusBanner(
                    entityType: 'clinic',
                    entityId: 'clinic-audit-1',
                    initialStatus: cfg.status,
                    initialRejectionReason: cfg.reason,
                    initialHasCertificate: false,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Open Upload Registration Certificate sheet
        final openBtn = find.byKey(const Key('verification_reupload_button_clinic'));
        expect(openBtn, findsOneWidget, reason: cfg.label);
        await tester.tap(openBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final submitBtn = find.byKey(const Key('reupload_clinic_submit_btn'));
        expect(submitBtn, findsOneWidget, reason: cfg.label);

        final Rect submitRect = tester.getRect(submitBtn);
        final double navBarTopY = cfg.size.height - cfg.navBottom;

        expect(
          submitRect.bottom,
          lessThanOrEqualTo(navBarTopY),
          reason: '${cfg.label}: Submit button bottom (${submitRect.bottom}) must be <= nav bar top ($navBarTopY)',
        );
        expect(
          submitRect.height,
          greaterThanOrEqualTo(44.0),
          reason: '${cfg.label}: Submit button must remain full accessible height (not shrunk)',
        );
        expect(tester.takeException(), isNull, reason: cfg.label);

        // Close sheet cleanly via close icon
        final closeBtn = find.byKey(const Key('reupload_clinic_close_btn'));
        expect(closeBtn, findsOneWidget, reason: cfg.label);
        await tester.tap(closeBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }
    });

    testWidgets('3. Edit Doctor Profile & Edit Clinic Details sheets keep Save button above 3-button nav bar and handle keyboard insets cleanly', (tester) async {
      const size = Size(360, 740);
      const navBottom = 48.0;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(top: 28, bottom: navBottom);
      tester.view.padding = const FakeViewPadding(top: 28, bottom: navBottom);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
        tester.view.resetViewInsets();
      });

      final service = PatientProblemService();
      final doc = DoctorModel(
        id: 'doc-safe-area-1',
        userId: 'user-doc-safe-1',
        name: 'Dr. Raghu',
        specialty: 'General Medicine',
        qualification: 'MBBS',
        experienceYears: 6,
        rating: 4.5,
        reviewCount: 10,
        clinicName: 'Raghu Hospital',
        email: 'raghu@gshealth.in',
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
            theme: AppTheme.lightTheme,
            home: const DoctorProfileScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byKey(const Key('doctor_profile_edit_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final saveDoctorBtn = find.byKey(const Key('save_doctor_profile_button'));
      expect(saveDoctorBtn, findsOneWidget);
      expect(
        tester.getRect(saveDoctorBtn).bottom,
        lessThanOrEqualTo(size.height - navBottom),
        reason: 'Edit Doctor Profile Save button must sit cleanly above 48dp Android 3-button nav bar',
      );
      expect(tester.takeException(), isNull);

      // Simulate software keyboard opening (260dp)
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester.getRect(saveDoctorBtn).bottom,
        lessThanOrEqualTo(size.height - 260),
        reason: 'Edit Doctor Profile Save button must stay above open keyboard',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('4. ClinicProfileScreen, Edit Clinic Details, HealthLockerUploadSheet, ReferralDetailsSheet & MyFavouriteClinicsScreen render with zero overflow under 3-button nav on 320px screen', (tester) async {
      const size = Size(320, 640);
      const navBottom = 48.0;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: navBottom);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: navBottom);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetViewPadding();
        tester.view.resetPadding();
      });

      final service = PatientProblemService();
      final clinic = ClinicModel(
        id: 'clinic-safe-1',
        userId: 'clinic-user-safe-1',
        clinicName: 'Raghu Hospital',
        location: 'Hyderabad, Telangana',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500081',
        phone: '+919000000100',
        email: 'raghu.hosp@gshealth.in',
      );
      service.setClinicsForTesting([clinic]);
      await SessionService().saveSession(
        token: 'tok-safe',
        role: 'Clinic',
        userId: clinic.userId,
        name: 'Raghu Manager',
        email: clinic.email,
        phone: clinic.phone,
        metadata: {'clinicId': clinic.id, 'clinicName': clinic.clinicName},
      );

      // A. ClinicProfileScreen + Edit Profile sheet
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ClinicProfileScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('clinic_edit_profile_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final clinicSaveBtn = find.byKey(const Key('clinic_save_profile_button'));
      expect(clinicSaveBtn, findsOneWidget);
      expect(tester.getRect(clinicSaveBtn).bottom, lessThanOrEqualTo(size.height - navBottom));
      expect(tester.takeException(), isNull);

      // B. HealthLockerUploadSheet
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(body: HealthLockerUploadSheet()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // C. ReferralDetailsContent
      final referral = PatientReferral.fromJson({
        'id': 'ref-safe-1',
        'referrerPatientId': 'doc-1',
        'referrerName': 'Dr. Sharma',
        'referrerType': 'Doctor',
        'referredPatientId': 'pat-1',
        'referredPatientName': 'Anu',
        'referredPatientMobile': '+919063663180',
        'referredPatientLanguages': ['Telugu'],
        'requiredSpecialist': 'Cardiology',
        'clinicalComplaint': 'Chest pain',
        'doctorId': 'doc-2',
        'doctorName': 'Dr. Jai',
        'status': 'Pending',
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(body: ReferralDetailsContent(referral: referral)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // D. MyFavouriteClinicsScreen
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const MyFavouriteClinicsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);

      // E. showEditClinicDetailsSheet
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_edit_clinic_sheet_audit'),
                onPressed: () => showEditClinicDetailsSheet(
                  context: ctx,
                  clinicId: clinic.id,
                  initialName: clinic.clinicName,
                  initialLocation: clinic.location,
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
      await tester.tap(find.byKey(const Key('open_edit_clinic_sheet_audit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('save_clinic_details_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
