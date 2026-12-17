import 'dart:typed_data';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/utils/record_file_helper.dart';
import 'package:dentaguru/features/clinic/presentation/widgets/clinic_refer_patient_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _samplePng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

PickedRecordFile _imgFile(String name) => PickedRecordFile(
      name: name,
      extension: 'PNG',
      mimeType: 'image/png',
      sizeBytes: _samplePng.length,
      bytes: _samplePng,
    );

PickedRecordFile _pdfFile(String name) => PickedRecordFile(
      name: name,
      extension: 'PDF',
      mimeType: 'application/pdf',
      sizeBytes: 3072,
      bytes: Uint8List.fromList(List.filled(3072, 65)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ClinicReferPatientSheet.debugPickGalleryOverride = null;
    ClinicReferPatientSheet.debugPickCameraOverride = null;
    ClinicReferPatientSheet.debugPickPdfOverride = null;
    ApiService.debugFetchClinicPatientsOverride = null;
    ApiService.debugSearchClinicReferralDestinationsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    ApiService.debugUploadDentalRecordOverride = null;
  });

  tearDown(() {
    ClinicReferPatientSheet.debugPickGalleryOverride = null;
    ClinicReferPatientSheet.debugPickCameraOverride = null;
    ClinicReferPatientSheet.debugPickPdfOverride = null;
    ApiService.debugFetchClinicPatientsOverride = null;
    ApiService.debugSearchClinicReferralDestinationsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
    ApiService.debugUploadDentalRecordOverride = null;
  });

  testWidgets(
    'Clinic Refer Patient supports Gallery, Camera, PDF, max 5 limit, 6th blocked, remove, upload failure & retry without duplicate referral',
    (WidgetTester tester) async {
      int referralCreateCount = 0;
      int uploadAttemptCount = 0;
      final uploadedFiles = <String>[];
      bool submittedCallbackFired = false;

      ApiService.debugFetchClinicPatientsOverride = ({String search = ''}) async => [
            {
              'id': 'pat-clinic-1',
              'name': 'Suresh Kumar',
              'phone': '9063663180',
              'city': 'Warangal',
              'pincode': '506001',
            },
          ];

      ApiService.debugSearchClinicReferralDestinationsOverride = ({
        required String query,
        String type = 'all',
      }) async =>
          (
            clinics: <Map<String, dynamic>>[],
            doctors: <Map<String, dynamic>>[
              {
                'id': 'doc-spec-1',
                'name': 'Dr. Nikhil Sharma',
                'specialty': 'Cardiologist',
                'clinicName': 'Devis Clinic',
                'city': 'Hyderabad',
              },
            ],
            error: null,
          );

      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        referralCreateCount++;
        return {
          'success': true,
          'referralId': 'REF-CLINIC-001',
          'referral': {'id': 'ref-clinic-db-1', 'status': 'Pending'},
        };
      };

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
        uploadAttemptCount++;
        if (uploadAttemptCount == 2) {
          return {'success': false, 'message': 'Simulated upload failure'};
        }
        uploadedFiles.add(fileName);
        return {'success': true, 'record': {'id': 'rec-$uploadAttemptCount'}};
      };

      ClinicReferPatientSheet.debugPickGalleryOverride = () async => [
            _imgFile('scan_1.png'),
            _imgFile('scan_2.png'),
            _imgFile('scan_3.png'),
          ];
      ClinicReferPatientSheet.debugPickCameraOverride = () async => _imgFile('cam_photo.png');
      ClinicReferPatientSheet.debugPickPdfOverride = () async => _pdfFile('ecg_report.pdf');

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => ClinicReferPatientSheet.show(
                    ctx,
                    clinicId: 'clinic-raghu',
                    clinicName: 'Raghu Hospital',
                    onReferralSubmitted: () => submittedCallbackFired = true,
                  ),
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      // Select patient
      await tester.tap(find.text('Suresh Kumar'));
      await tester.pumpAndSettle();

      // Switch to Individual Doctor tab & search
      await tester.tap(find.textContaining('Individual Doctor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('clinic_refer_dest_search_input')), 'Nikhil');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dr. Nikhil Sharma'));
      await tester.pumpAndSettle();

      // Enter mandatory Referral Reason
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_reason_input')));
      await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Cardiology evaluation');
      await tester.pumpAndSettle();

      // Verify initial 0/5 heading
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_attachments_heading')));
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (0/5)'),
        findsOneWidget,
      );

      // Gallery (3) -> Camera (4) -> PDF (5)
      await tester.tap(find.byKey(const Key('clinic_refer_gallery_btn')));
      await tester.pumpAndSettle();
      expect(find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (3/5)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clinic_refer_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (4/5)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('clinic_refer_pdf_btn')));
      await tester.pumpAndSettle();
      expect(find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (5/5)'), findsOneWidget);
      expect(find.text('ecg_report.pdf'), findsOneWidget);

      // 6th attachment blocked
      await tester.tap(find.byKey(const Key('clinic_refer_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clinic_refer_attachment_error')), findsOneWidget);
      expect(find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (5/5)'), findsOneWidget);

      // Remove 3 attachments -> 2 remaining (scan_1.png & ecg_report.pdf)
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_remove_attachment_1')));
      await tester.tap(find.byKey(const Key('clinic_refer_remove_attachment_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('clinic_refer_remove_attachment_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('clinic_refer_remove_attachment_1')));
      await tester.pumpAndSettle();
      expect(find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (2/5)'), findsOneWidget);

      // Submit -> 2nd attachment fails -> Retry Upload shown, sheet stays open, no duplicate referral
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.tap(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.pumpAndSettle();

      expect(referralCreateCount, 1);
      expect(submittedCallbackFired, isFalse);
      expect(find.text('Retry Upload'), findsOneWidget);

      // Retry Upload -> reuses referral ID (still 1!) and completes
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.tap(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.pumpAndSettle();

      expect(referralCreateCount, 1);
      expect(submittedCallbackFired, isTrue);
      expect(uploadedFiles, containsAll(['scan_1.png', 'ecg_report.pdf']));
    },
  );

  testWidgets(
    'Clinic Refer Patient supports New / Unregistered Patient with mobile normalization, validation, PDF attachment, and zero fake patient UUID',
    (WidgetTester tester) async {
      Map<String, dynamic>? capturedPayload;
      final uploadedFiles = <String>[];
      bool submittedFired = false;

      ApiService.debugFetchClinicPatientsOverride = ({String search = ''}) async => [];
      ApiService.debugSearchClinicReferralDestinationsOverride = ({
        required String query,
        String type = 'all',
      }) async =>
          (
            clinics: <Map<String, dynamic>>[],
            doctors: <Map<String, dynamic>>[
              {
                'id': 'doc-spec-2',
                'name': 'Dr. Raghu Verma',
                'specialty': 'Orthopedics',
                'clinicName': 'Raghu Hospital',
                'city': 'Hanumakonda',
              },
            ],
            error: null,
          );

      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        capturedPayload = Map<String, dynamic>.from(payload);
        return {
          'success': true,
          'referralId': 'REF-CLINIC-NEW-1',
          'referral': {'id': 'ref-clinic-new-db-1', 'status': 'Pending'},
        };
      };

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
        uploadedFiles.add(fileName);
        return {'success': true, 'record': {'id': 'rec-new-1'}};
      };

      ClinicReferPatientSheet.debugPickPdfOverride = () async => _pdfFile('xray_new_patient.pdf');

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => ClinicReferPatientSheet.show(
                    ctx,
                    clinicId: 'clinic-devis',
                    clinicName: 'Devis Clinic',
                    onReferralSubmitted: () => submittedFired = true,
                  ),
                  child: const Text('Open New Patient Sheet'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open New Patient Sheet'));
      await tester.pumpAndSettle();

      // Switch to New Patient mode
      await tester.tap(find.byKey(const Key('clinic_refer_patient_mode_new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('clinic_refer_new_patient_form')), findsOneWidget);

      // Select destination doctor & enter reason first, then test invalid mobile validation
      await tester.ensureVisible(find.textContaining('Individual Doctor'));
      await tester.tap(find.textContaining('Individual Doctor'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('clinic_refer_dest_search_input')), 'Raghu');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dr. Raghu Verma'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('clinic_refer_reason_input')));
      await tester.enterText(find.byKey(const Key('clinic_refer_reason_input')), 'Knee pain evaluation');
      await tester.pumpAndSettle();

      // Invalid mobile & empty name rejected
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_new_patient_mobile')));
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '12345');
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.tap(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.pumpAndSettle();
      expect(capturedPayload, isNull);
      expect(find.text('Patient full name is required.'), findsOneWidget);
      expect(find.text('Enter a valid 10-digit Indian mobile number.'), findsOneWidget);

      // Fill valid unregistered new patient with +91 country code
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_new_patient_name')));
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_name')), 'Kiran Reddy');
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_mobile')), '+91 98480 12345');
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_age')), '36');
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_city')), 'Warangal');
      await tester.enterText(find.byKey(const Key('clinic_refer_new_patient_pincode')), '506001');
      await tester.pumpAndSettle();

      // Attach PDF report & submit
      await tester.ensureVisible(find.byKey(const Key('clinic_refer_pdf_btn')));
      await tester.tap(find.byKey(const Key('clinic_refer_pdf_btn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.tap(find.byKey(const Key('clinic_refer_submit_btn')));
      await tester.pumpAndSettle();

      expect(submittedFired, isTrue);
      expect(capturedPayload, isNotNull);
      expect((capturedPayload!['referredPatientId'] ?? '').toString(), isEmpty);
      expect(capturedPayload!['autoCreateReferredPatient'], isFalse);
      expect(capturedPayload!['referredPatientName'], 'Kiran Reddy');
      expect(capturedPayload!['referredPatientMobile'], '9848012345');
      expect(capturedPayload!['referredPatientCity'], 'Warangal');
      expect(capturedPayload!['referredPatientPincode'], '506001');
      expect(uploadedFiles, contains('xray_new_patient.pdf'));
    },
  );
}
