import 'dart:typed_data';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/record_file_helper.dart';
import 'package:dentaguru/core/widgets/referral_details_sheet.dart';
import 'package:dentaguru/features/patient/presentation/widgets/favourite_doctor_refer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Valid 1x1 transparent PNG bytes so Image.memory renders cleanly in tests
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
      sizeBytes: 2048,
      bytes: Uint8List.fromList(List.filled(2048, 65)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleDoctor = DoctorModel.fromJson({
    'id': 'doc-fav-1',
    'name': 'Dr. Nikhil Sharma',
    'specialty': 'Cardiologist',
    'qualification': 'MD Cardiology',
    'clinicName': 'Devis Clinic',
    'city': 'Hyderabad',
    'pincode': '500100',
    'phone': '8985732915',
    'email': 'nikhil@example.com',
    'status': 'Available',
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FavouriteDoctorReferDialog.debugPickGalleryOverride = null;
    FavouriteDoctorReferDialog.debugPickCameraOverride = null;
    FavouriteDoctorReferDialog.debugPickPdfOverride = null;
    ApiService.debugUploadDentalRecordOverride = null;
    ApiService.debugFetchReferralAttachmentsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  tearDown(() {
    FavouriteDoctorReferDialog.debugPickGalleryOverride = null;
    FavouriteDoctorReferDialog.debugPickCameraOverride = null;
    FavouriteDoctorReferDialog.debugPickPdfOverride = null;
    ApiService.debugUploadDentalRecordOverride = null;
    ApiService.debugFetchReferralAttachmentsOverride = null;
    ApiService.debugCreateReferralPayloadOverride = null;
  });

  testWidgets(
    'Refer a Friend supports Gallery, Camera, PDF, max 5 limit, 6th blocked, remove, upload failure & retry without duplicate referral',
    (WidgetTester tester) async {
      int referralCreateCount = 0;
      int uploadAttemptCount = 0;
      final uploadedFileNames = <String>[];

      ApiService.debugCreateReferralPayloadOverride = (payload) async {
        referralCreateCount++;
        return {
          'success': true,
          'referralId': 'REF-ATT-001',
          'referral': {
            'id': 'ref-db-001',
            'referral_code': 'REF-ATT-001',
            'referred_patient_name': payload['referredPatientName'],
            'referred_patient_mobile': payload['referredPatientMobile'],
            'doctor_id': payload['doctorId'],
            'doctor_name': payload['doctorName'],
            'status': 'Pending',
            'created_at': '2026-12-17T10:00:00Z',
          },
        };
      };

      // Fail on the 2nd file the first time, then succeed on retry!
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
          return {'success': false, 'message': 'Simulated network failure'};
        }
        uploadedFileNames.add(fileName);
        return {
          'success': true,
          'record': {'id': 'rec-$uploadAttemptCount', 'fileName': fileName},
        };
      };

      FavouriteDoctorReferDialog.debugPickGalleryOverride = () async => [
            _imgFile('xray_1.png'),
            _imgFile('xray_2.png'),
            _imgFile('xray_3.png'),
          ];
      FavouriteDoctorReferDialog.debugPickCameraOverride = () async => _imgFile('camera_1.png');
      FavouriteDoctorReferDialog.debugPickPdfOverride = () async => _pdfFile('blood_report.pdf');

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FavouriteDoctorReferDialog(favouriteDoctor: sampleDoctor),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify initial 0/5 heading & 3 buttons
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (0/5)'),
        findsOneWidget,
      );

      // 1. Pick 3 images from Gallery -> 3/5
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_gallery_btn')));
      await tester.tap(find.byKey(const Key('refer_dialog_gallery_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (3/5)'),
        findsOneWidget,
      );

      // 2. Capture 1 image from Camera -> 4/5
      await tester.tap(find.byKey(const Key('refer_dialog_camera_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (4/5)'),
        findsOneWidget,
      );

      // 3. Pick 1 PDF -> 5/5
      await tester.tap(find.byKey(const Key('refer_dialog_pdf_btn')));
      await tester.pumpAndSettle();
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (5/5)'),
        findsOneWidget,
      );
      expect(find.text('blood_report.pdf'), findsOneWidget);

      // 4. Attempt 6th attachment -> blocked with clear limit message
      await tester.tap(find.byKey(const Key('refer_dialog_camera_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('refer_dialog_attachment_error')), findsOneWidget);
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (5/5)'),
        findsOneWidget,
      );

      // 5. Remove 3 items leaving 2 (xray_1.png & blood_report.pdf)
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_remove_attachment_1')));
      await tester.tap(find.byKey(const Key('refer_dialog_remove_attachment_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('refer_dialog_remove_attachment_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('refer_dialog_remove_attachment_1')));
      await tester.pumpAndSettle();
      expect(
        find.text('ATTACH PHOTOS, X-RAYS OR REPORTS (OPTIONAL) (2/5)'),
        findsOneWidget,
      );

      // Fill friend name & mobile
      await tester.ensureVisible(find.byKey(const Key('refer_friend_name_field')));
      await tester.enterText(find.byKey(const Key('refer_friend_name_field')), 'Suresh Kumar');
      await tester.enterText(find.byKey(const Key('refer_friend_mobile_field')), '9063663180');
      await tester.pumpAndSettle();

      // Submit -> 2nd attachment fails -> does NOT show success, shows Retry Upload!
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();

      expect(referralCreateCount, 1);
      expect(find.byKey(const Key('refer_dialog_success_view')), findsNothing);
      expect(find.byKey(const Key('refer_dialog_error_banner')), findsOneWidget);
      expect(find.text('Retry Upload'), findsOneWidget);

      // Retry Upload -> reuses referral ID (no duplicate referral!) and uploads remaining PDF
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();

      expect(referralCreateCount, 1); // ZERO duplicate referrals!
      expect(find.byKey(const Key('refer_dialog_success_view')), findsOneWidget);
      expect(uploadedFileNames, containsAll(['xray_1.png', 'blood_report.pdf']));
    },
  );

  testWidgets(
    'Referral submission works cleanly without attachments (optional) and receiving doctor sees attached files in ReferralDetailsContent',
    (WidgetTester tester) async {
      ApiService.debugCreateReferralPayloadOverride = (payload) async => {
            'success': true,
            'referralId': 'REF-NO-ATT',
            'referral': {
              'id': 'ref-no-att',
              'referral_code': 'REF-NO-ATT',
              'referred_patient_name': payload['referredPatientName'],
              'referred_patient_mobile': payload['referredPatientMobile'],
              'doctor_id': payload['doctorId'],
              'doctor_name': payload['doctorName'],
              'status': 'Pending',
              'created_at': '2026-12-17T10:00:00Z',
            },
          };

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: FavouriteDoctorReferDialog(favouriteDoctor: sampleDoctor),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('refer_friend_name_field')), 'Ramesh');
      await tester.enterText(find.byKey(const Key('refer_friend_mobile_field')), '9876543210');
      await tester.ensureVisible(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.tap(find.byKey(const Key('refer_dialog_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('refer_dialog_success_view')), findsOneWidget);

      // Verify Receiving Doctor ReferralDetailsContent displays authorized attachments
      ApiService.debugFetchReferralAttachmentsOverride = (referralId) async => {
            'success': true,
            'referralId': referralId,
            'count': 2,
            'attachments': [
              {
                'id': 'rec-img-1',
                'fileName': 'chest_xray.jpg',
                'fileType': 'JPG',
                'mimeType': 'image/jpeg',
                'fileSize': 102400,
              },
              {
                'id': 'rec-pdf-1',
                'fileName': 'lab_report.pdf',
                'fileType': 'PDF',
                'mimeType': 'application/pdf',
                'fileSize': 512000,
              },
            ],
          };

      final refModel = PatientReferral.fromJson({
        'id': 'ref-db-001',
        'referral_code': 'REF-ATT-001',
        'referred_patient_name': 'Suresh Kumar',
        'referred_patient_mobile': '9063663180',
        'doctor_id': 'doc-fav-1',
        'doctor_name': 'Dr. Nikhil Sharma',
        'status': 'Pending',
        'created_at': '2026-12-17T10:00:00Z',
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ReferralDetailsContent(
                referral: refModel,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('referral_section_attachments')), findsOneWidget);
      expect(find.text('MEDICAL ATTACHMENTS (2)'), findsOneWidget);
      expect(find.text('chest_xray.jpg'), findsOneWidget);
      expect(find.text('lab_report.pdf'), findsOneWidget);
      expect(find.text('Open PDF'), findsOneWidget);
    },
  );
}
