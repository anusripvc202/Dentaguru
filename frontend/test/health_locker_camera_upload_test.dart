import 'dart:convert';
import 'dart:typed_data';
import 'package:dentaguru/core/constants/gs_health_brand_assets.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/document_capture_processor.dart';
import 'package:dentaguru/core/utils/record_file_helper.dart';
import 'package:dentaguru/features/patient/presentation/widgets/health_locker_upload_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Valid embedded PNG fixture for realistic image decoding, rotation, cropping, and multi-page PDF combining
  final Uint8List validSamplePng = base64Decode(kGsHealthAppIconBase64);

  setUp(() {
    final svc = PatientProblemService();
    svc.currentPatient = PatientProfile(
      id: 'pat-locker-test-001',
      name: 'Ananya Sharma',
      email: 'ananya@gshealth.test',
      phone: '9000011111',
    );
  });

  tearDown(() {
    RecordFileHelper.testCameraCaptureOverride = null;
    RecordFileHelper.testFilePickerOverride = null;
    RecordFileHelper.testMultiFilePickerOverride = null;
    ApiService.debugUploadDentalRecordOverride = null;
  });

  group('Health Locker — Camera Capture, Preview, Multi-Page PDF & Upload', () {
    test('1. DocumentCaptureProcessor rotates, crops, and combines multiple captured pages into a valid %PDF-1.4 binary', () async {
      final rotated = await DocumentCaptureProcessor.rotateImageBytes(validSamplePng, quarterTurns: 1);
      expect(rotated.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]));

      final cropped = await DocumentCaptureProcessor.cropImageMargins(validSamplePng, marginFraction: 0.10);
      expect(cropped.sublist(0, 4), equals(<int>[0x89, 0x50, 0x4E, 0x47]));

      final page1 = PickedRecordFile(
        name: 'rx_page_1.png',
        extension: 'PNG',
        mimeType: 'image/png',
        sizeBytes: validSamplePng.length,
        bytes: validSamplePng,
      );
      final page2 = PickedRecordFile(
        name: 'rx_page_2.png',
        extension: 'PNG',
        mimeType: 'image/png',
        sizeBytes: rotated.length,
        bytes: rotated,
      );

      final pdfBytes = await DocumentCaptureProcessor.combineImagesToPdf(
        [page1, page2],
        documentTitle: 'Cardiology Prescription',
      );
      final pdfHeader = ascii.decode(pdfBytes.sublist(0, 8));
      expect(pdfHeader, startsWith('%PDF-1.4'));
      final pdfText = latin1.decode(pdfBytes);
      expect(pdfText, contains('/Count 2'));
      expect(pdfText, contains('%%EOF'));
    });

    testWidgets('2. Upload sheet renders two separate options (Take Photo / Use Camera & Upload from Gallery / Files) and category-specific fields cleanly on narrow 360px mobile', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: HealthLockerUploadSheet(
                initialSection: HealthLockerUploadSection.healthRecords,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify both separate upload options & front/rear camera switcher
      final camFinder = find.byKey(const Key('locker_option_take_photo'));
      final filesFinder = find.byKey(const Key('locker_option_upload_files'));
      expect(camFinder, findsOneWidget);
      expect(filesFinder, findsOneWidget);
      expect(tester.getRect(camFinder).right, lessThanOrEqualTo(tester.getRect(filesFinder).left));
      expect(find.byKey(const Key('camera_lens_rear_chip')), findsOneWidget);
      expect(find.byKey(const Key('camera_lens_front_chip')), findsOneWidget);

      // Health Records shows Record Title & Record Date
      expect(find.text('Record Title *'), findsOneWidget);
      expect(find.text('Record Date (Optional)'), findsOneWidget);

      // Switch to Prescriptions -> shows Prescription Title & Doctor Name
      await tester.tap(find.byKey(const Key('upload_section_prescriptions')));
      await tester.pumpAndSettle();
      expect(find.text('Prescription Title *'), findsOneWidget);
      expect(find.byKey(const Key('record_doctor_name_field')), findsOneWidget);

      // Switch to Medical Reports -> shows Report Name & Hospital / Lab Name
      await tester.tap(find.byKey(const Key('upload_section_medical_reports')));
      await tester.pumpAndSettle();
      expect(find.text('Report Name *'), findsOneWidget);
      expect(find.byKey(const Key('record_hospital_lab_field')), findsOneWidget);
    });

    testWidgets('3. Camera capture opens preview with Retake, Rotate, Crop, Use Photo, supports multi-page capture, and uploads combined PDF with metadata', (tester) async {
      int cameraInvokeCount = 0;
      bool capturedWithFrontLens = false;
      RecordFileHelper.testCameraCaptureOverride = ({bool useFrontCamera = false}) async {
        cameraInvokeCount += 1;
        capturedWithFrontLens = useFrontCamera;
        return CameraCaptureResult(
          file: PickedRecordFile(
            name: 'cam_page_$cameraInvokeCount.png',
            extension: 'PNG',
            mimeType: 'image/png',
            sizeBytes: validSamplePng.length,
            bytes: validSamplePng,
          ),
        );
      };

      Map<String, dynamic>? uploadedMeta;
      ApiService.debugUploadDentalRecordOverride = ({
        required String patientId,
        required String title,
        required String category,
        required String fileName,
        required String fileType,
        required int fileSize,
        String doctorName = '',
        String hospitalOrLabName = '',
        String recordDate = '',
        String captureSource = 'file_upload',
        int pageCount = 1,
      }) async {
        uploadedMeta = {
          'patientId': patientId,
          'title': title,
          'category': category,
          'fileName': fileName,
          'fileType': fileType,
          'fileSize': fileSize,
          'doctorName': doctorName,
          'hospitalOrLabName': hospitalOrLabName,
          'captureSource': captureSource,
          'pageCount': pageCount,
        };
        return {
          'success': true,
          'record': {
            'id': 'rec-uploaded-001',
            'patientId': patientId,
            'title': title,
            'category': category,
            'fileName': fileName,
            'fileType': fileType,
            'fileSize': fileSize,
            'pageCount': pageCount,
            'captureSource': captureSource,
          },
        };
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: HealthLockerUploadSheet(
                initialSection: HealthLockerUploadSection.medicalReports,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Front camera & capture first photo -> Retake -> Use Photo
      await tester.tap(find.byKey(const Key('camera_lens_front_chip')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('locker_option_take_photo')));
      await tester.pumpAndSettle();

      expect(capturedWithFrontLens, isTrue);
      expect(find.byKey(const Key('camera_photo_preview_dialog')), findsOneWidget);

      // Tap Retake -> triggers camera capture #2
      await tester.tap(find.byKey(const Key('camera_preview_retake_btn')));
      await tester.pumpAndSettle();
      expect(cameraInvokeCount, equals(2));

      Future<void> waitForAsyncImageWork() async {
        for (int i = 0; i < 60; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
          await tester.pump();
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();
      }

      // Rotate right & Use Photo (wait for dart:ui rasterization in FakeAsync)
      await tester.tap(find.byKey(const Key('preview_rotate_right_btn')));
      await tester.pump();
      await waitForAsyncImageWork();
      await tester.tap(find.byKey(const Key('camera_preview_use_photo_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locker_page_tile_0')), findsOneWidget);

      // Capture second page via Add Page
      await tester.tap(find.byKey(const Key('locker_add_another_page_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('camera_preview_use_photo_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locker_page_tile_1')), findsOneWidget);
      expect(find.byKey(const Key('locker_combine_pdf_switch')), findsOneWidget);

      // Fill Report Name & Hospital/Lab Name & submit combined multi-page PDF
      await tester.enterText(find.byKey(const Key('record_name_field')), 'Lipid Profile Lab Report');
      await tester.enterText(find.byKey(const Key('record_hospital_lab_field')), 'Apollo Diagnostics');
      await tester.ensureVisible(find.byKey(const Key('locker_upload_submit_btn')));
      await tester.tap(find.byKey(const Key('locker_upload_submit_btn')));
      await tester.pump();
      await waitForAsyncImageWork();

      expect(uploadedMeta, isNotNull);
      expect(uploadedMeta!['title'], equals('Lipid Profile Lab Report'));
      expect(uploadedMeta!['category'], equals('Medical Report'));
      expect(uploadedMeta!['hospitalOrLabName'], equals('Apollo Diagnostics'));
      expect(uploadedMeta!['fileType'], equals('PDF'));
      expect(uploadedMeta!['captureSource'], equals('camera_multipage_pdf'));
      expect(uploadedMeta!['pageCount'], equals(2));
    });

    testWidgets('4. Camera permission denial shows fallback to Gallery/Files, and upload network failure shows graceful inline error', (tester) async {
      RecordFileHelper.testCameraCaptureOverride = ({bool useFrontCamera = false}) async {
        return const CameraCaptureResult(
          permissionDenied: true,
          errorMessage: 'Camera permission was denied. Please enable Camera permission or use Upload from Gallery / Files.',
        );
      };
      RecordFileHelper.testMultiFilePickerOverride = () async => [
            PickedRecordFile(
              name: 'prescription_scan.pdf',
              extension: 'PDF',
              mimeType: 'application/pdf',
              sizeBytes: 1024,
              bytes: Uint8List.fromList(ascii.encode('%PDF-1.4\n%%EOF\n')),
            ),
          ];
      ApiService.debugUploadDentalRecordOverride = ({
        required String patientId,
        required String title,
        required String category,
        required String fileName,
        required String fileType,
        required int fileSize,
        String doctorName = '',
        String hospitalOrLabName = '',
        String recordDate = '',
        String captureSource = 'file_upload',
        int pageCount = 1,
      }) async =>
          {'success': false, 'message': 'Network timeout while uploading document.'};

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: HealthLockerUploadSheet(
                initialSection: HealthLockerUploadSection.prescriptions,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger camera permission denial
      await tester.tap(find.byKey(const Key('locker_option_take_photo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locker_upload_error_banner')), findsOneWidget);
      expect(find.byKey(const Key('permission_denied_fallback_upload_btn')), findsOneWidget);

      // Use fallback Gallery/Files picker
      await tester.tap(find.byKey(const Key('permission_denied_fallback_upload_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('locker_page_tile_0')), findsOneWidget);

      // Submit -> verify network error handled gracefully
      await tester.ensureVisible(find.byKey(const Key('locker_upload_submit_btn')));
      await tester.tap(find.byKey(const Key('locker_upload_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Network timeout'), findsOneWidget);
    });
  });
}
