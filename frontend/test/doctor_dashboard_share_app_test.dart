import 'package:dentaguru/core/constants/app_share_config.dart';
import 'package:dentaguru/core/services/app_share_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/dentist/presentation/screens/dentist_timeline.dart';
import 'package:dentaguru/features/dentist/presentation/screens/doctor_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String expectedDoctorPromoMessage =
      'Discover GS Health! Connect with healthcare professionals, manage '
      'appointments, and access convenient healthcare services. '
      'Download the GS Health app today.';
  const String verifiedPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=in.gshealth.app';
  const String verifiedAppStoreUrl =
      'https://apps.apple.com/in/app/gs-health/id6509876543';

  final sampleDoctor = DoctorModel(
    id: 'doc-share-001',
    userId: 'user-doc-share-001',
    name: 'Dr. Kavitha Rao',
    specialty: 'Cardiology',
    qualification: 'MBBS, MD, DM',
    experienceYears: 12,
    rating: 4.9,
    reviewCount: 38,
    clinicName: 'Metro Heart Centre',
    city: 'Hyderabad',
    phone: '9000012345',
    email: 'kavitha.private@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹700',
  );

  final samplePatient = PatientProfile(
    id: 'pat-share-009',
    name: 'Rohan PrivatePatient',
    phone: '9876599999',
    email: 'rohan.private@gshealth.test',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();
    final svc = PatientProblemService();
    svc.setDoctorsForTesting([sampleDoctor]);
    svc.currentDoctor = sampleDoctor;
    svc.currentPatient = samplePatient;
  });

  tearDown(() {
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();
  });

  group('Doctor Dashboard — Share App Feature', () {
    test('1. Doctor promotional message uses exact professional copy, verified store links only, and zero doctor/patient PII', () {
      // Without configured links -> never invents placeholder URLs
      final noLinkText = AppShareConfig.buildShareText(
        promotionalMessageOverride: AppShareConfig.doctorPromotionalMessage,
      );
      expect(noLinkText, equals(expectedDoctorPromoMessage));
      expect(noLinkText, isNot(contains('play.google.com')));
      expect(noLinkText, isNot(contains('apps.apple.com')));

      // With verified Google Play & Apple App Store URLs
      AppShareConfig.debugPlayStoreUrlOverride = verifiedPlayStoreUrl;
      AppShareConfig.debugAppStoreUrlOverride = verifiedAppStoreUrl;
      final fullText = AppShareConfig.buildShareText(
        promotionalMessageOverride: AppShareConfig.doctorPromotionalMessage,
      );
      expect(fullText, contains(expectedDoctorPromoMessage));
      expect(fullText, contains(verifiedPlayStoreUrl));
      expect(fullText, contains(verifiedAppStoreUrl));

      // Zero doctor or patient personal info
      expect(fullText, isNot(contains('Kavitha')));
      expect(fullText, isNot(contains('9000012345')));
      expect(fullText, isNot(contains('kavitha.private')));
      expect(fullText, isNot(contains('doc-share-001')));
      expect(fullText, isNot(contains('Rohan')));
      expect(fullText, isNot(contains('9876599999')));
    });

    testWidgets(
      '2. Android: Doctor Dashboard Share App button opens native share sheet directly with exact Doctor message and official download link',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        AppShareConfig.debugPlayStoreUrlOverride = verifiedPlayStoreUrl;
        AppShareService.debugIsWebOverride = false;
        AppShareService.debugTargetPlatformOverride = TargetPlatform.android;

        String? sharedText;
        String? sharedSubject;
        String? sharedUrl;
        AppShareService.debugNativeShareOverride = ({
          required String text,
          required String subject,
          String? url,
        }) async {
          sharedText = text;
          sharedSubject = subject;
          sharedUrl = url;
          return true;
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DentistTimelineScreen(initialTabIndex: 0),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        final shareBtn = find.byKey(const Key('doctor_dashboard_share_app_button'));
        expect(shareBtn, findsOneWidget);
        expect(find.text('Share App'), findsOneWidget);

        await tester.ensureVisible(shareBtn);
        await tester.tap(shareBtn);
        await tester.pump(const Duration(milliseconds: 400));

        expect(sharedText, isNotNull);
        expect(sharedText, contains(expectedDoctorPromoMessage));
        expect(sharedText, contains(verifiedPlayStoreUrl));
        expect(sharedSubject, equals('Download GS Health'));
        expect(sharedUrl, equals(verifiedPlayStoreUrl));
        expect(find.text('Share sheet opened. Choose an app to share GS Health.'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      '3. Web Desktop fallback: when Web Share API is unavailable, Share App opens interactive sheet with WhatsApp, Instagram, Facebook, More Sharing Apps & Copy Link',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1024, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        AppShareConfig.debugPlayStoreUrlOverride = verifiedPlayStoreUrl;
        AppShareService.debugIsWebOverride = true;
        AppShareService.debugNativeShareOverride = ({
          required String text,
          required String subject,
          String? url,
        }) async =>
            false;

        final launchedUris = <Uri>[];
        AppShareService.debugCanLaunchUrlOverride = (uri) async => uri.host == 'wa.me';
        AppShareService.debugLaunchUrlOverride = (uri, mode) async {
          launchedUris.add(uri);
          return true;
        };

        String? copiedClipboard;
        AppShareService.debugClipboardWriteOverride = (value) async {
          copiedClipboard = value;
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DentistTimelineScreen(initialTabIndex: 0),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        final shareBtn = find.byKey(const Key('doctor_dashboard_share_app_button'));
        await tester.ensureVisible(shareBtn);
        await tester.tap(shareBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        // Modal bottom sheet opens with preview & all channels
        expect(find.byKey(const Key('doctor_share_app_sheet')), findsOneWidget);
        expect(find.byKey(const Key('doctor_share_app_preview_text')), findsOneWidget);
        expect(find.byKey(const Key('share_app_whatsapp_btn')), findsOneWidget);
        expect(find.byKey(const Key('share_app_instagram_btn')), findsOneWidget);
        expect(find.byKey(const Key('share_app_facebook_btn')), findsOneWidget);
        expect(find.byKey(const Key('share_app_more_apps_btn')), findsOneWidget);
        expect(find.byKey(const Key('share_app_copy_link_btn')), findsOneWidget);

        // 3a) WhatsApp sharing on Web launches https://wa.me/?text=... with exact Doctor message & verified URL
        await tester.tap(find.byKey(const Key('share_app_whatsapp_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(launchedUris, isNotEmpty);
        expect(launchedUris.last.host, equals('wa.me'));
        expect(launchedUris.last.queryParameters['text'], contains(expectedDoctorPromoMessage));
        expect(launchedUris.last.queryParameters['text'], contains(verifiedPlayStoreUrl));

        // 3b) Copy Link fallback copies exact verified official download URL
        await tester.tap(find.byKey(const Key('share_app_copy_link_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(copiedClipboard, equals(verifiedPlayStoreUrl));

        // 3c) Facebook unsupported -> opens fallback dialog cleanly
        await tester.tap(find.byKey(const Key('share_app_facebook_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const Key('share_app_fallback_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('share_fallback_copy_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(copiedClipboard, equals(verifiedPlayStoreUrl));

        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      '4. Doctor Profile screen also exposes Share App menu item and triggers Web Share API cleanly',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        AppShareConfig.debugPlayStoreUrlOverride = verifiedPlayStoreUrl;
        AppShareService.debugIsWebOverride = true;

        bool webShareInvoked = false;
        String? webShareText;
        AppShareService.debugNativeShareOverride = ({
          required String text,
          required String subject,
          String? url,
        }) async {
          webShareInvoked = true;
          webShareText = text;
          return true;
        };

        await tester.pumpWidget(
          const MaterialApp(
            home: DoctorProfileScreen(),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));

        final profileShareBtn = find.byKey(const Key('doctor_profile_share_app_button'));
        await tester.scrollUntilVisible(
          profileShareBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump();
        expect(profileShareBtn, findsOneWidget);

        await tester.tap(profileShareBtn);
        await tester.pump(const Duration(milliseconds: 400));

        expect(webShareInvoked, isTrue);
        expect(webShareText, contains(expectedDoctorPromoMessage));
        expect(webShareText, contains(verifiedPlayStoreUrl));
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
