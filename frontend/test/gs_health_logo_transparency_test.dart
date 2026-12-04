import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dentaguru/core/constants/gs_health_brand_assets.dart';
import 'package:dentaguru/core/widgets/denta_guru_logo.dart';
import 'package:dentaguru/core/widgets/session_gate_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  Future<ui.Image> decodeBase64Png(String b64) async {
    final Uint8List bytes = base64Decode(b64);
    expect(bytes.length, greaterThan(8));
    // Verify strict PNG magic bytes (%PNG)
    expect(bytes.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]));
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  test('Embedded GS HEALTH logo assets are valid transparent RGBA PNGs with original dimensions', () async {
    final lightLogo = await decodeBase64Png(kGsHealthLogoBase64);
    final darkLogo = await decodeBase64Png(kGsHealthLogoDarkBgBase64);
    final lightIcon = await decodeBase64Png(kGsHealthAppIconBase64);
    final darkIcon = await decodeBase64Png(kGsHealthAppIconDarkBgBase64);

    expect(lightLogo.width, 1024);
    expect(lightLogo.height, 682);
    expect(darkLogo.width, 1024);
    expect(darkLogo.height, 682);
    expect(lightIcon.width, 512);
    expect(lightIcon.height, 512);
    expect(darkIcon.width, 512);
    expect(darkIcon.height, 512);

    // Confirm corner pixels have alpha == 0 (completely transparent, not white rectangle)
    for (final img in [lightLogo, darkLogo, lightIcon, darkIcon]) {
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bd, isNotNull);
      // Top-left pixel (0,0) alpha byte is index 3
      expect(bd!.getUint8(3), equals(0), reason: 'Top-left corner pixel must be transparent');
      // Bottom-right pixel alpha byte
      final lastPixelAlphaOffset = (img.width * img.height - 1) * 4 + 3;
      expect(bd.getUint8(lastPixelAlphaOffset), equals(0), reason: 'Bottom-right corner pixel must be transparent');
    }
  });

  testWidgets('DentaGuruLogo renders without any white box, border, shadow, or container on light & dark backgrounds', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          backgroundColor: Color(0xFF0F172A),
          body: Column(
            children: [
              DentaGuruLogo(height: 36, darkBg: false),
              DentaGuruLogo(height: 46, darkBg: true),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DentaGuruLogo), findsNWidgets(2));
    // Verify NO Container or DecoratedBox wrapper is inside DentaGuruLogo
    expect(
      find.descendant(of: find.byType(DentaGuruLogo), matching: find.byType(Container)),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(DentaGuruLogo), matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(
      find.descendant(of: find.byType(DentaGuruLogo), matching: find.byType(Image)),
      findsNWidgets(2),
    );
  });

  testWidgets('SessionGateScreen renders DentaGuruToothIcon directly without white circle background container', (WidgetTester tester) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const SessionGateScreen()),
        GoRoute(path: '/login', builder: (_, __) => const Scaffold(body: Text('Login'))),
      ],
    );

    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    final iconFinder = find.byType(DentaGuruToothIcon);
    expect(iconFinder, findsOneWidget);

    final iconWidget = tester.widget<DentaGuruToothIcon>(iconFinder);
    expect(iconWidget.darkBg, isTrue);

    // Ensure no ClipOval or white circular Container wraps DentaGuruToothIcon
    expect(find.ancestor(of: iconFinder, matching: find.byType(ClipOval)), findsNothing);

    // Drain pending navigation timers cleanly
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('GsHealthLogo renders only the crisp centered logo image with no duplicate text', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Center(child: GsHealthLogo(height: 48, darkBg: false)),
              Center(child: GsHealthLogo(height: 52, darkBg: true)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(GsHealthLogo), findsNWidgets(2));
    expect(find.descendant(of: find.byType(GsHealthLogo), matching: find.byType(Image)), findsNWidgets(2));
    expect(find.descendant(of: find.byType(GsHealthLogo), matching: find.byType(Text)), findsNothing);
    final firstImage = tester.widget<Image>(find.descendant(of: find.byType(GsHealthLogo), matching: find.byType(Image)).first);
    expect(firstImage.filterQuality, equals(FilterQuality.high));
    expect(firstImage.height, greaterThanOrEqualTo(52.0));
  });

  test('GS Health logo & app icon PNGs have cleanly separated G and S letters (zero collision) and exact horizontal centering', () async {
    final lightLogo = await decodeBase64Png(kGsHealthLogoBase64);
    final bd = await lightLogo.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(bd, isNotNull);
    final bytes = bd!.buffer.asUint8List();

    int gMaxX = -1;
    int sMinX = 99999;
    int allMinX = 99999;
    int allMaxX = -1;

    for (int y = 0; y < lightLogo.height; y++) {
      for (int x = 0; x < lightLogo.width; x++) {
        final idx = (y * lightLogo.width + x) * 4;
        final r = bytes[idx];
        final b = bytes[idx + 2];
        final a = bytes[idx + 3];
        if (a > 20) {
          if (x < allMinX) allMinX = x;
          if (x > allMaxX) allMaxX = x;
          if (y < 375) {
            // Navy G letter
            if (b - r > 20 && x > gMaxX) gMaxX = x;
            // Red S + leaf (to the right of x=480, excluding bottom arc)
            if (r - b > 40 && x >= 480 && x < sMinX) sMinX = x;
          }
        }
      }
    }

    final gsGap = sMinX - gMaxX;
    expect(gsGap, greaterThanOrEqualTo(50),
        reason: 'G and S must be clearly separated without overlapping (actual gap: $gsGap px)');

    final artworkCenterX = (allMinX + allMaxX) / 2.0;
    expect((artworkCenterX - 512.0).abs(), lessThanOrEqualTo(2.0),
        reason: 'Logo artwork must be horizontally centered inside the 1024px canvas (actual center: $artworkCenterX)');

    // Also verify square app_icon.png has clearly separated G and S (no interlocking collision)
    final lightIcon = await decodeBase64Png(kGsHealthAppIconBase64);
    final iconBd = await lightIcon.toByteData(format: ui.ImageByteFormat.rawRgba);
    final iconBytes = iconBd!.buffer.asUint8List();
    int iconGMaxX = -1;
    int iconSMinX = 99999;
    for (int y = 0; y < 310; y++) {
      for (int x = 0; x < lightIcon.width; x++) {
        final idx = (y * lightIcon.width + x) * 4;
        final r = iconBytes[idx];
        final b = iconBytes[idx + 2];
        final a = iconBytes[idx + 3];
        if (a > 20) {
          if (b - r > 20 && x > iconGMaxX) iconGMaxX = x;
          if (r - b > 40 && x >= 230 && x < iconSMinX) iconSMinX = x;
        }
      }
    }
    expect(iconSMinX - iconGMaxX, greaterThanOrEqualTo(20),
        reason: 'App icon G and S must be clearly separated without collision');
  });

  test('All Android mipmap launcher PNGs are valid %PNG files with cleanly separated G and S letters (zero collision)', () async {
    final mipmaps = <String, int>{
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png': 48,
      'android/app/src/main/res/mipmap-hdpi/ic_launcher.png': 72,
      'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png': 96,
      'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png': 144,
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png': 192,
    };

    for (final entry in mipmaps.entries) {
      final file = File(entry.key);
      expect(file.existsSync(), isTrue, reason: 'Missing ${entry.key}');
      final bytes = file.readAsBytesSync();
      expect(bytes.length, greaterThan(8));
      // Rule #4: strict %PNG binary signature
      expect(bytes.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]),
          reason: '${entry.key} must have a valid %PNG header');

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final img = frame.image;
      expect(img.width, entry.value, reason: '${entry.key} width');
      expect(img.height, entry.value, reason: '${entry.key} height');

      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      expect(bd, isNotNull);
      final rgba = bd!.buffer.asUint8List();

      int gMaxX = -1;
      int sMinX = 99999;
      final yStart = (img.height * 0.20).round();
      final yEnd = (img.height * 0.56).round();
      for (int y = yStart; y < yEnd; y++) {
        for (int x = 0; x < img.width; x++) {
          final idx = (y * img.width + x) * 4;
          final r = rgba[idx];
          final b = rgba[idx + 2];
          final a = rgba[idx + 3];
          if (a > 30) {
            if (b - r > 20 && r < 90 && x < (img.width * 0.55).round()) {
              if (x > gMaxX) gMaxX = x;
            }
            if (r - b > 40 && x > (img.width * 0.45).round()) {
              if (x < sMinX) sMinX = x;
            }
          }
        }
      }
      final gap = sMinX - gMaxX;
      expect(gap, greaterThanOrEqualTo(3),
          reason: '${entry.key}: G and S must not collide (actual gap: $gap px)');
    }
  });

  testWidgets('GsHealthLogo scales responsively and stays exactly horizontally centered with true aspect ratio across mobile, tablet, and desktop', (WidgetTester tester) async {
    final viewports = <String, Size>{
      'mobile': const Size(390, 844),
      'tablet': const Size(768, 1024),
      'desktop': const Size(1440, 900),
    };
    final recordedHeights = <String, double>{};

    for (final entry in viewports.entries) {
      tester.view.physicalSize = entry.value;
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(height: 16),
                Center(
                  child: GsHealthLogo(
                    key: Key('responsive_gs_logo'),
                    height: 64,
                    alignment: Alignment.center,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rect = tester.getRect(find.byKey(const Key('responsive_gs_logo')));
      final centerX = (rect.left + rect.right) / 2.0;
      final expectedCenterX = entry.value.width / 2.0;

      // Exact horizontal center check
      expect((centerX - expectedCenterX).abs(), lessThanOrEqualTo(1.0),
          reason: '${entry.key}: logo centerX ($centerX) should equal viewport center ($expectedCenterX)');

      // True aspect ratio (1024 / 682 ~= 1.5015) with zero stretching/distortion
      final ratio = rect.width / rect.height;
      expect((ratio - (1024.0 / 682.0)).abs(), lessThanOrEqualTo(0.05),
          reason: '${entry.key}: logo aspect ratio ($ratio) must match original 1024:682');

      // No horizontal clipping
      expect(rect.left, greaterThan(0));
      expect(rect.right, lessThan(entry.value.width));

      recordedHeights[entry.key] = rect.height;
    }

    // Responsive scaling increases cleanly across mobile < tablet < desktop
    expect(recordedHeights['mobile']!, greaterThanOrEqualTo(64.0));
    expect(recordedHeights['tablet']!, greaterThan(recordedHeights['mobile']!));
    expect(recordedHeights['desktop']!, greaterThan(recordedHeights['tablet']!));

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

