import 'dart:typed_data';

import 'package:dentaguru/core/constants/app_share_config.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_share_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_profile_screen.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/gs_health_clinic_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Minimal valid 1x1 PNG image bytes
final Uint8List _validPngBytes = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;
  final List<Map<String, dynamic>> uploadCalls = [];
  final List<String> removeCoverCalls = [];
  final List<Map<String, dynamic>> updateProfilePayloads = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    uploadCalls.clear();
    removeCoverCalls.clear();
    updateProfilePayloads.clear();
    debugPickClinicCoverImageOverride = null;
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
    await SessionService().saveSession(
      userId: 'clinic-A-user',
      name: 'Sunrise Dental & Health',
      email: 'sunrise@gshealth.test',
      role: 'CLINIC',
      token: 'tok-clinic-a',
      metadata: const {
        'clinicId': 'clinic-A',
        'clinicName': 'Sunrise Dental & Health',
        'phone': '9000010001',
      },
    );
    service.setAuthenticatedClinicSession(
      id: 'clinic-A',
      clinicName: 'Sunrise Dental & Health',
      location: 'Banjara Hills, Hyderabad',
    );

    ApiService.debugUploadClinicCoverPhotoOverride = ({
      required String clinicId,
      required Uint8List bytes,
      required String fileName,
      required String mimeType,
    }) async {
      uploadCalls.add({
        'clinicId': clinicId,
        'size': bytes.length,
        'fileName': fileName,
        'mimeType': mimeType,
      });
      return {
        'success': true,
        'coverImageUrl': 'https://storage.test/dentaguru-storage/clinic-covers/$clinicId/$fileName',
      };
    };

    ApiService.debugRemoveClinicCoverPhotoOverride = ({required String clinicId}) async {
      removeCoverCalls.add(clinicId);
      return {'success': true, 'coverImageUrl': ''};
    };

    ApiService.debugUpdateClinicProfileOverride = (Map<String, dynamic> payload) async {
      updateProfilePayloads.add(payload);
      return {'success': true};
    };
  });

  tearDown(() async {
    debugPickClinicCoverImageOverride = null;
    ApiService.debugUploadClinicCoverPhotoOverride = null;
    ApiService.debugRemoveClinicCoverPhotoOverride = null;
    ApiService.debugUpdateClinicProfileOverride = null;
    AppShareConfig.resetTestOverrides();
    AppShareService.resetTestOverrides();
    await SessionService().clearSession();
    await service.clearAllData();
  });

  testWidgets('1. Edit Clinic Details removes Cover URL input & Add Department, supports gallery upload, preview, Change Photo, Remove Photo & validation', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final List<Map<String, dynamic>> savedSnapshots = [];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_edit_btn'),
                onPressed: () => showEditClinicDetailsSheet(
                  context: ctx,
                  clinicId: 'clinic-A',
                  initialName: 'Sunrise Dental & Health',
                  initialLocation: 'Banjara Hills, Hyderabad',
                  initialCoverUrl: '',
                  onSave: ({
                    required String name,
                    required String location,
                    required String coverUrl,
                    Uint8List? coverBytes,
                    bool removeCoverPhoto = false,
                    List<String> departmentIds = const [],
                    List<String> departmentNames = const [],
                  }) async {
                    savedSnapshots.add({
                      'name': name,
                      'location': location,
                      'coverUrl': coverUrl,
                      'hasBytes': coverBytes != null,
                      'removeCoverPhoto': removeCoverPhoto,
                    });
                  },
                ),
                child: const Text('Open Edit'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('open_edit_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Cover Photo URL text field MUST be removed
    expect(find.byKey(const Key('edit_clinic_cover_field')), findsNothing);
    expect(find.textContaining('Cover Photo URL'), findsNothing);

    // Add Department / Departments MUST NOT be present in Edit Clinic Details
    expect(find.text('Departments'), findsNothing);
    expect(find.textContaining('Add Department'), findsNothing);

    // Upload Cover Photo button is visible when no photo exists
    expect(find.byKey(const Key('edit_clinic_upload_cover_btn')), findsOneWidget);
    expect(find.byKey(const Key('edit_clinic_cover_preview')), findsOneWidget);

    // Invalid file type MUST show validation error
    debugPickClinicCoverImageOverride = () async => PickedClinicCoverImage(
          bytes: Uint8List.fromList('not-an-image-file-bytes'.codeUnits),
          fileName: 'document.pdf',
          mimeType: 'application/pdf',
        );
    await tester.tap(find.byKey(const Key('edit_clinic_upload_cover_btn')));
    await tester.pump();
    expect(find.byKey(const Key('edit_clinic_cover_error')), findsOneWidget);
    expect(find.textContaining('JPG, JPEG, PNG, or WebP'), findsWidgets);

    // Valid PNG file shows preview + Change Photo & Remove Photo buttons
    debugPickClinicCoverImageOverride = () async => PickedClinicCoverImage(
          bytes: _validPngBytes,
          fileName: 'clinic_cover.png',
          mimeType: 'image/png',
        );
    await tester.tap(find.byKey(const Key('edit_clinic_upload_cover_btn')));
    await tester.pump();
    expect(find.byKey(const Key('edit_clinic_cover_error')), findsNothing);
    expect(find.text('New photo selected'), findsOneWidget);
    expect(find.byKey(const Key('edit_clinic_change_cover_btn')), findsOneWidget);
    expect(find.byKey(const Key('edit_clinic_remove_cover_btn')), findsOneWidget);

    // Tap Remove Photo -> reverts to Upload Cover Photo
    await tester.tap(find.byKey(const Key('edit_clinic_remove_cover_btn')));
    await tester.pump();
    expect(find.byKey(const Key('edit_clinic_upload_cover_btn')), findsOneWidget);

    // Pick PNG again and Save Changes -> uploads to storage and passes URL to onSave
    await tester.tap(find.byKey(const Key('edit_clinic_upload_cover_btn')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('save_clinic_details_button')));
    await tester.tap(find.byKey(const Key('save_clinic_details_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(uploadCalls.length, 1);
    expect(uploadCalls.first['clinicId'], 'clinic-A');
    expect(uploadCalls.first['mimeType'], 'image/png');
    expect(savedSnapshots.length, 1);
    expect(
      savedSnapshots.first['coverUrl'],
      'https://storage.test/dentaguru-storage/clinic-covers/clinic-A/clinic_cover.png',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('2. Upload failure preserves existing saved cover photo and displays inline error', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    bool onSaveCalled = false;
    ApiService.debugUploadClinicCoverPhotoOverride = ({
      required String clinicId,
      required Uint8List bytes,
      required String fileName,
      required String mimeType,
    }) async {
      return {
        'success': false,
        'message': 'Storage temporarily unavailable. Existing photo preserved.',
      };
    };

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                key: const Key('open_edit_fail_btn'),
                onPressed: () => showEditClinicDetailsSheet(
                  context: ctx,
                  clinicId: 'clinic-A',
                  initialName: 'Sunrise Dental & Health',
                  initialLocation: 'Banjara Hills, Hyderabad',
                  initialCoverUrl: 'https://storage.test/dentaguru-storage/clinic-covers/existing.jpg',
                  initialCoverBytes: _validPngBytes,
                  onSave: ({
                    required String name,
                    required String location,
                    required String coverUrl,
                    Uint8List? coverBytes,
                    bool removeCoverPhoto = false,
                    List<String> departmentIds = const [],
                    List<String> departmentNames = const [],
                  }) async {
                    onSaveCalled = true;
                  },
                ),
                child: const Text('Open Edit'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byKey(const Key('open_edit_fail_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Change Photo with valid PNG, then simulate backend storage error
    debugPickClinicCoverImageOverride = () async => PickedClinicCoverImage(
          bytes: _validPngBytes,
          fileName: 'replacement.png',
          mimeType: 'image/png',
        );
    await tester.tap(find.byKey(const Key('edit_clinic_change_cover_btn')));
    await tester.pump();

    await tester.ensureVisible(find.byKey(const Key('save_clinic_details_button')));
    await tester.tap(find.byKey(const Key('save_clinic_details_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(onSaveCalled, isFalse);
    expect(find.byKey(const Key('edit_clinic_cover_error')), findsOneWidget);
    expect(find.textContaining('Existing photo preserved'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('3. Clinic Profile displays saved cover photo & Share App button (native share + web Copy Link fallback)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // Save cover photo bytes + URL in clinic state
    await service.updateClinicDetails(
      clinicId: 'clinic-A',
      clinicName: 'Sunrise Dental & Health',
      location: 'Banjara Hills, Hyderabad',
      coverImageUrl: 'https://storage.test/dentaguru-storage/clinic-covers/clinic-A/saved.png',
      coverImageBytes: _validPngBytes,
    );

    AppShareConfig.debugPlayStoreUrlOverride =
        'https://play.google.com/store/apps/details?id=com.gshealth.app';

    String? sharedTextViaNative;
    AppShareService.debugNativeShareOverride = ({
      required String text,
      required String subject,
      String? url,
    }) async {
      sharedTextViaNative = text;
      return true;
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ClinicProfileScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    // Saved Cover Photo is displayed on Clinic Profile
    expect(find.byKey(const Key('clinic_profile_cover_photo')), findsOneWidget);

    // Share App button is visible on Clinic Profile
    final shareBtn = find.byKey(const Key('clinic_profile_share_app_button'));
    expect(shareBtn, findsOneWidget);

    // Tap Share App -> triggers native share sheet with exact clinic message & verified Play Store URL
    await tester.ensureVisible(shareBtn);
    await tester.tap(shareBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(sharedTextViaNative, isNotNull);
    expect(
      sharedTextViaNative!,
      contains(
        'Discover GS Health! Connect with healthcare professionals, manage clinic services, and access convenient healthcare features. Download the GS Health app today.',
      ),
    );
    expect(
      sharedTextViaNative!,
      contains('https://play.google.com/store/apps/details?id=com.gshealth.app'),
    );

    // Now test fallback when native share is unavailable (e.g. desktop web) -> opens Share modal with Copy Link
    AppShareService.debugNativeShareOverride = ({
      required String text,
      required String subject,
      String? url,
    }) async =>
        false;

    await tester.tap(shareBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.byKey(const Key('clinic_share_app_sheet')), findsOneWidget);
    expect(find.byKey(const Key('clinic_share_app_options_section')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
