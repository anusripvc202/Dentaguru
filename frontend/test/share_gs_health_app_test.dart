import 'package:dentaguru/core/constants/app_share_config.dart';
import 'package:dentaguru/core/services/app_share_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/widgets/share_app_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const String sampleVerifiedPlayStoreUrl =
      'https://play.google.com/store/apps/details?id=in.gshealth.patient';
  const String sampleVerifiedAppStoreUrl =
      'https://apps.apple.com/in/app/gs-health/id6501234567';

  setUp(() {
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();
    final svc = PatientProblemService();
    svc.currentPatient = PatientProfile(
      id: 'pat-share-test-001',
      name: 'Priya Menon',
      email: 'priya.private@gshealth.test',
      phone: '9876500001',
    );
  });

  tearDown(() {
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();
  });

  group('Share GS Health App — Configuration & Verified Store Links', () {
    test('9. Verified app download links: accepts real Play Store & optional App Store URLs, rejects fake/placeholder links, never invents URLs, and never includes patient PII', () {
      // Default local/staging build without configured store URLs must NEVER invent a fake URL
      expect(AppShareConfig.playStoreUrl, isEmpty);
      expect(AppShareConfig.appStoreUrl, isEmpty);
      expect(AppShareConfig.hasVerifiedDownloadLink, isFalse);
      final defaultMsg = AppShareConfig.buildShareText();
      expect(defaultMsg, contains('Discover GS Health'));
      expect(defaultMsg, isNot(contains('play.google.com')));
      expect(defaultMsg, isNot(contains('apps.apple.com')));

      // Reject placeholder / fake / non-HTTPS store URLs
      AppShareConfig.debugPlayStoreUrlOverride =
          'https://play.google.com/store/apps/details?id=com.example.dentaguru';
      AppShareConfig.debugAppStoreUrlOverride =
          'https://apps.apple.com/app/gs-health/id000000';
      expect(AppShareConfig.playStoreUrl, isEmpty);
      expect(AppShareConfig.appStoreUrl, isEmpty);

      AppShareConfig.debugPlayStoreUrlOverride =
          'http://play.google.com/store/apps/details?id=in.gshealth.patient';
      expect(AppShareConfig.playStoreUrl, isEmpty);

      // Accept verified Google Play Store URL only (iOS omitted when unavailable)
      AppShareConfig.debugPlayStoreUrlOverride = sampleVerifiedPlayStoreUrl;
      AppShareConfig.debugAppStoreUrlOverride = '';
      expect(AppShareConfig.playStoreUrl, equals(sampleVerifiedPlayStoreUrl));
      expect(AppShareConfig.appStoreUrl, isEmpty);
      final androidOnlyMsg = AppShareConfig.buildShareText();
      expect(androidOnlyMsg, contains(sampleVerifiedPlayStoreUrl));
      expect(androidOnlyMsg, isNot(contains('App Store:')));

      // Accept verified iOS App Store URL only when available
      AppShareConfig.debugAppStoreUrlOverride = sampleVerifiedAppStoreUrl;
      final bothStoresMsg = AppShareConfig.buildShareText();
      expect(bothStoresMsg, contains(sampleVerifiedPlayStoreUrl));
      expect(bothStoresMsg, contains(sampleVerifiedAppStoreUrl));

      // Verify zero patient PII leaks into shared message
      expect(bothStoresMsg, isNot(contains('Priya')));
      expect(bothStoresMsg, isNot(contains('9876500001')));
      expect(bothStoresMsg, isNot(contains('priya.private')));
      expect(bothStoresMsg, isNot(contains('pat-share-test-001')));
    });
  });

  group('Share GS Health App — Platform Sharing (Android APK & Web Browser)', () {
    test('2 & 7. Android APK WhatsApp sharing uses native whatsapp:// deep link and falls back to targeted package intent', () async {
      AppShareConfig.debugPlayStoreUrlOverride = sampleVerifiedPlayStoreUrl;
      AppShareService.debugIsWebOverride = false;
      AppShareService.debugTargetPlatformOverride = TargetPlatform.android;

      Uri? launchedUri;
      AppShareService.debugCanLaunchUrlOverride = (uri) async => uri.scheme == 'whatsapp';
      AppShareService.debugLaunchUrlOverride = (uri, mode) async {
        launchedUri = uri;
        return true;
      };

      final res = await AppShareService.shareViaWhatsApp();
      expect(res.status, equals(AppShareOutcomeStatus.launchedApp));
      expect(launchedUri, isNotNull);
      expect(launchedUri!.scheme, equals('whatsapp'));
      expect(launchedUri!.queryParameters['text'], contains('Discover GS Health'));
      expect(launchedUri!.queryParameters['text'], contains(sampleVerifiedPlayStoreUrl));

      // When deep link cannot launch, Android falls back to targeted WhatsApp package intent
      List<String>? targetedPackages;
      AppShareService.debugCanLaunchUrlOverride = (_) async => false;
      AppShareService.debugTargetedAppShareOverride = ({
        required String text,
        required String subject,
        required List<String> androidPackages,
      }) async {
        targetedPackages = androidPackages;
        return true;
      };

      final targetedRes = await AppShareService.shareViaWhatsApp();
      expect(targetedRes.status, equals(AppShareOutcomeStatus.launchedApp));
      expect(targetedPackages, contains('com.whatsapp'));
    });

    test('8. Web browser sharing launches wa.me for WhatsApp, Facebook sharer URL, Instagram web tab, and supports Web Share API', () async {
      AppShareConfig.debugPlayStoreUrlOverride = sampleVerifiedPlayStoreUrl;
      AppShareService.debugIsWebOverride = true;

      final launchedUris = <Uri>[];
      String? copiedText;
      AppShareService.debugCanLaunchUrlOverride = (_) async => true;
      AppShareService.debugLaunchUrlOverride = (uri, mode) async {
        launchedUris.add(uri);
        return true;
      };
      AppShareService.debugClipboardWriteOverride = (text) async {
        copiedText = text;
      };

      // WhatsApp on Web
      final waRes = await AppShareService.shareViaWhatsApp();
      expect(waRes.status, equals(AppShareOutcomeStatus.launchedApp));
      expect(launchedUris.last.host, equals('wa.me'));
      expect(launchedUris.last.queryParameters['text'], contains(sampleVerifiedPlayStoreUrl));

      // Facebook on Web
      final fbRes = await AppShareService.shareViaFacebook();
      expect(fbRes.status, equals(AppShareOutcomeStatus.launchedApp));
      expect(launchedUris.last.host, equals('www.facebook.com'));
      expect(launchedUris.last.path, equals('/sharer/sharer.php'));
      expect(launchedUris.last.queryParameters['u'], equals(sampleVerifiedPlayStoreUrl));
      expect(launchedUris.last.queryParameters['quote'], contains('Discover GS Health'));

      // Instagram on Web copies ready message and opens instagram.com without claiming auto-share
      final igRes = await AppShareService.copyAndOpenInstagram();
      expect(igRes.status, equals(AppShareOutcomeStatus.launchedApp));
      expect(igRes.copiedToClipboard, isTrue);
      expect(copiedText, contains('Discover GS Health'));
      expect(copiedText, contains(sampleVerifiedPlayStoreUrl));
      expect(launchedUris.last.host, equals('www.instagram.com'));
      expect(igRes.message.toLowerCase(), isNot(contains('automatically shared')));

      // Web Share API / Native Share Sheet
      bool nativeCalled = false;
      AppShareService.debugNativeShareOverride = ({
        required String text,
        required String subject,
        String? url,
      }) async {
        nativeCalled = true;
        return true;
      };
      final nativeRes = await AppShareService.openNativeShareSheet();
      expect(nativeCalled, isTrue);
      expect(nativeRes.status, equals(AppShareOutcomeStatus.openedNativeShareSheet));
    });

    test('5 & 6. Missing social apps return fallback gracefully and Copy Link copies verified URL cleanly', () async {
      AppShareConfig.debugPlayStoreUrlOverride = sampleVerifiedPlayStoreUrl;
      AppShareService.debugIsWebOverride = false;
      AppShareService.debugTargetPlatformOverride = TargetPlatform.android;
      AppShareService.debugCanLaunchUrlOverride = (_) async => false;
      AppShareService.debugAppInstalledOverride = (_) async => false;
      AppShareService.debugTargetedAppShareOverride = ({
        required String text,
        required String subject,
        required List<String> androidPackages,
      }) async =>
          false;

      String? clipboardValue;
      AppShareService.debugClipboardWriteOverride = (text) async {
        clipboardValue = text;
      };

      // Missing WhatsApp -> graceful fallback
      final waMissing = await AppShareService.shareViaWhatsApp();
      expect(waMissing.status, equals(AppShareOutcomeStatus.unavailableNeedsFallback));
      expect(waMissing.appNotInstalled, isTrue);

      // Missing Facebook -> graceful fallback
      final fbMissing = await AppShareService.shareViaFacebook();
      expect(fbMissing.status, equals(AppShareOutcomeStatus.unavailableNeedsFallback));
      expect(fbMissing.appNotInstalled, isTrue);

      // Missing Instagram -> copies message and reports honestly that Instagram is not installed
      final igMissing = await AppShareService.copyAndOpenInstagram();
      expect(igMissing.appNotInstalled, isTrue);
      expect(igMissing.copiedToClipboard, isTrue);
      expect(igMissing.status, equals(AppShareOutcomeStatus.copiedToClipboard));
      expect(igMissing.message, contains('Instagram is not installed'));

      // Copy Link copies official verified URL
      final copyRes = await AppShareService.copyShareLinkOrMessage();
      expect(copyRes.status, equals(AppShareOutcomeStatus.copiedToClipboard));
      expect(copyRes.copiedToClipboard, isTrue);
      expect(clipboardValue, equals(sampleVerifiedPlayStoreUrl));
    });
  });

  group('Share GS Health App — Patient Profile UI & Interactions', () {
    testWidgets('1. Share App section is placed immediately below Refer a friend in Patient Profile with WhatsApp, Instagram, Facebook & Copy Link cleanly rendered on narrow 360px mobile', (tester) async {
      tester.view.physicalSize = const Size(360, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: PatientDashboardScreen(initialTabIndex: 4),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final referRow = find.byKey(const Key('profile_refer_friend_row'));
      final shareSection = find.byKey(const Key('profile_share_app_section'));
      final needHelpCard = find.byKey(const Key('profile_need_help_card'));

      // Scroll until Share App and Need Help cards are laid out inside the profile ListView
      await tester.scrollUntilVisible(
        needHelpCard,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      expect(referRow, findsOneWidget);
      expect(shareSection, findsOneWidget);
      expect(needHelpCard, findsOneWidget);

      // Verify exact placement: immediately below Refer a Friend and above Need Help
      final referBottomY = tester.getBottomLeft(referRow).dy;
      final shareTopY = tester.getTopLeft(shareSection).dy;
      final shareBottomY = tester.getBottomLeft(shareSection).dy;
      final needHelpTopY = tester.getTopLeft(needHelpCard).dy;

      expect(shareTopY, greaterThanOrEqualTo(referBottomY));
      expect(needHelpTopY, greaterThanOrEqualTo(shareBottomY));

      // Verify three separate social sharing options with labels
      expect(find.text('Share App'), findsOneWidget);
      expect(find.byKey(const Key('share_app_whatsapp_btn')), findsOneWidget);
      expect(find.byKey(const Key('share_app_instagram_btn')), findsOneWidget);
      expect(find.byKey(const Key('share_app_facebook_btn')), findsOneWidget);
      expect(find.byKey(const Key('share_app_copy_link_btn')), findsOneWidget);
      expect(find.text('WhatsApp'), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('Facebook'), findsOneWidget);

      // Confirm no RenderFlex overflow on narrow 360px viewport
      expect(tester.takeException(), isNull);
    });

    testWidgets('3, 4 & 5. Tapping Instagram opens ready-to-copy dialog, missing Facebook opens Copy Link fallback dialog, and Copy Link confirms clipboard copy', (tester) async {
      AppShareConfig.debugPlayStoreUrlOverride = sampleVerifiedPlayStoreUrl;
      AppShareService.debugIsWebOverride = false;
      AppShareService.debugTargetPlatformOverride = TargetPlatform.android;
      AppShareService.debugCanLaunchUrlOverride = (_) async => false;
      AppShareService.debugAppInstalledOverride = (_) async => false;
      AppShareService.debugTargetedAppShareOverride = ({
        required String text,
        required String subject,
        required List<String> androidPackages,
      }) async =>
          false;

      String? copiedClipboard;
      AppShareService.debugClipboardWriteOverride = (text) async {
        copiedClipboard = text;
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: ShareAppSection(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Tap Copy Link -> copies verified Play Store URL & displays honest SnackBar
      await tester.tap(find.byKey(const Key('share_app_copy_link_btn')));
      await tester.pumpAndSettle();
      expect(copiedClipboard, equals(sampleVerifiedPlayStoreUrl));
      expect(find.text('Official GS Health app link copied to clipboard.'), findsOneWidget);

      // 2) Tap Instagram -> opens Instagram dialog with ready-to-copy message
      await tester.tap(find.byKey(const Key('share_app_instagram_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('share_instagram_dialog')), findsOneWidget);
      expect(find.byKey(const Key('instagram_ready_message_text')), findsOneWidget);

      await tester.tap(find.byKey(const Key('instagram_copy_and_open_btn')));
      await tester.pumpAndSettle();
      expect(copiedClipboard, contains('Discover GS Health'));
      expect(find.textContaining('Instagram is not installed'), findsOneWidget);

      // 3) Tap Facebook when unavailable -> opens fallback dialog with Copy Link button
      await tester.tap(find.byKey(const Key('share_app_facebook_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('share_app_fallback_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const Key('share_fallback_copy_btn')));
      await tester.pumpAndSettle();
      expect(copiedClipboard, equals(sampleVerifiedPlayStoreUrl));
      expect(tester.takeException(), isNull);
    });
  });
}
