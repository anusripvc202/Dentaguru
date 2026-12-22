import 'dart:io';

import 'package:dentaguru/main.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  group('Mobile compatibility shell & platform config', () {
    testWidgets(
      'native wide tablet viewport (1024x768) does not wrap app in Web preview frame',
      (tester) async {
        expect(kIsWeb, isFalse);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1024, 768);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const ProviderScope(child: DentaGuruApp()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.text('9:41'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    testWidgets(
      'native landscape phone viewport (844x390) does not wrap app in Web preview frame',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(844, 390);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const ProviderScope(child: DentaGuruApp()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.text('9:41'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );

    test('iOS Info.plist declares required privacy descriptions and URL schemes', () {
      final plistFile = File('ios/Runner/Info.plist');
      expect(plistFile.existsSync(), isTrue);
      final content = plistFile.readAsStringSync();

      expect(content, contains('<string>GS HEALTH</string>'));
      expect(content, contains('NSCameraUsageDescription'));
      expect(content, contains('NSPhotoLibraryUsageDescription'));
      expect(content, contains('NSFaceIDUsageDescription'));
      expect(content, contains('LSApplicationQueriesSchemes'));
      for (final scheme in ['whatsapp', 'tel', 'mailto', 'https', 'geo']) {
        expect(content, contains('<string>$scheme</string>'));
      }
    });

    test('Android launcher icons all have valid PNG file signatures', () {
      final pngSig = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
      final resDir = Directory('android/app/src/main/res');
      expect(resDir.existsSync(), isTrue);

      final icons = resDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.contains('mipmap-') && f.path.endsWith('ic_launcher.png'))
          .toList();

      expect(icons.length, greaterThanOrEqualTo(5));
      for (final icon in icons) {
        final bytes = icon.readAsBytesSync();
        expect(bytes.length, greaterThanOrEqualTo(8), reason: icon.path);
        expect(bytes.sublist(0, 8), equals(pngSig), reason: icon.path);
      }
    });
  });
}
