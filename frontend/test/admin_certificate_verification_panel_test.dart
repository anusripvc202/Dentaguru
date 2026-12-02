import 'dart:convert';
import 'dart:typed_data';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_certificate_verification_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _twoPagePdfBytes = Uint8List.fromList(
  utf8.encode(
    '%PDF-1.4\n'
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>\nendobj\n'
    '3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n'
    '4 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n'
    '%%EOF',
  ),
);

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugFetchAdminDoctorsVerificationOverride = null;
    ApiService.debugFetchAdminClinicsVerificationOverride = null;
    ApiService.debugAdminFetchCertificateOverride = null;
    ApiService.debugAdminVerifyEntityOverride = null;
    ApiService.debugAdminRequestCertUploadOverride = null;
    ApiService.debugAdminFetchAuditHistoryOverride = null;
  });

  tearDown(() {
    ApiService.debugFetchAdminDoctorsVerificationOverride = null;
    ApiService.debugFetchAdminClinicsVerificationOverride = null;
    ApiService.debugAdminFetchCertificateOverride = null;
    ApiService.debugAdminVerifyEntityOverride = null;
    ApiService.debugAdminRequestCertUploadOverride = null;
    ApiService.debugAdminFetchAuditHistoryOverride = null;
  });

  testWidgets('1. PDF & Image in-app certificate preview supports zoom, fit-to-screen, page navigation, and inspect-before-approve', (tester) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final List<Map<String, dynamic>> reviewCalls = [];

    ApiService.debugFetchAdminDoctorsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 1, 'pending': 1, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
      'doctors': [
        {
          'id': 'doc-pdf-1',
          'name': 'Dr. Niharika',
          'specialty': 'Neurology',
          'qualification': 'DM Neurology',
          'licenseNumber': 'TMC-2026-441',
          'phone': '9381194774',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': true,
          'isLegacyUnverified': false,
          'certificateFileName': 'council_2page.pdf',
          'certificateMimeType': 'application/pdf',
          'submittedAt': '2026-12-01T09:15:00.000Z',
          'auditHistory': [],
        }
      ],
    };

    ApiService.debugFetchAdminClinicsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 1, 'pending': 1, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
      'clinics': [
        {
          'id': 'clinic-img-1',
          'clinicName': 'Apollo Smiles Clinic',
          'clinicAddress': 'Madhapur Hitech City, Hyderabad',
          'phone': '9000111222',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': true,
          'isLegacyUnverified': false,
          'certificateFileName': 'dmho_registration.png',
          'certificateMimeType': 'image/png',
          'submittedAt': '2026-12-01T10:30:00.000Z',
          'auditHistory': [],
        }
      ],
    };

    ApiService.debugAdminFetchCertificateOverride = ({required String entityType, required String entityId}) async {
      if (entityType == 'clinic') {
        return {
          'success': true,
          'fileName': 'dmho_registration.png',
          'mimeType': 'image/png',
          'base64': base64Encode(_validPngBytes),
        };
      }
      return {
        'success': true,
        'fileName': 'council_2page.pdf',
        'mimeType': 'application/pdf',
        'base64': base64Encode(_twoPagePdfBytes),
      };
    };

    ApiService.debugAdminVerifyEntityOverride = ({
      required String entityType,
      required String entityId,
      required String status,
      String? rejectionReason,
    }) async {
      reviewCalls.add({
        'entityType': entityType,
        'entityId': entityId,
        'status': status,
        'rejectionReason': rejectionReason,
      });
      return {'success': true, 'message': 'Approved'};
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: AdminCertificateVerificationPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Doctor card displays all required fields
    expect(find.text('Dr. Niharika'), findsOneWidget);
    expect(find.textContaining('Neurology'), findsOneWidget);
    expect(find.textContaining('DM Neurology'), findsOneWidget);
    expect(find.textContaining('TMC-2026-441'), findsOneWidget);
    expect(find.textContaining('9381194774'), findsOneWidget);
    expect(find.textContaining('council_2page.pdf'), findsOneWidget);

    // Attempting Approve before viewing certificate prompts Admin to inspect first
    await tester.tap(find.byKey(const Key('admin_approve_doctor_doc-pdf-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_inspect_before_approve_dialog')), findsOneWidget);
    expect(reviewCalls, isEmpty);

    // Click View Certificate from prompt -> opens PDF viewer with zoom, fit, and page nav
    await tester.tap(find.byKey(const Key('admin_inspect_before_approve_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('admin_cert_viewer_dialog')), findsOneWidget);
    expect(find.byKey(const Key('admin_cert_pdf_viewer_surface')), findsOneWidget);
    expect(find.byKey(const Key('admin_cert_preview_download_btn')), findsOneWidget);
    expect(find.text('Page 1 / 2'), findsOneWidget);
    expect(find.text('Fit'), findsWidgets);

    // Navigate to Page 2 / 2
    await tester.tap(find.byKey(const Key('admin_cert_next_page_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Page 2 / 2'), findsOneWidget);

    // Zoom In -> 125%, Fit -> Fit
    await tester.tap(find.byKey(const Key('admin_cert_zoom_in_btn')));
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_cert_fit_btn')));
    await tester.pumpAndSettle();
    expect(find.text('Fit'), findsWidgets);

    // Close viewer -> card now remembers certificate was inspected & allows Approve
    await tester.tap(find.byKey(const Key('admin_cert_viewer_close_icon')));
    await tester.pumpAndSettle();
    expect(find.text('View Certificate (Inspected)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_approve_doctor_doc-pdf-1')));
    await tester.pumpAndSettle();
    expect(reviewCalls.length, 1);
    expect(reviewCalls.first['entityType'], 'doctor');
    expect(reviewCalls.first['status'], 'APPROVED');

    // Switch to Clinic tab -> open PNG DM&HO certificate viewer -> zoom & approve inside viewer
    await tester.tap(find.byKey(const Key('admin_verify_clinics_tab')));
    await tester.pumpAndSettle();
    expect(find.text('Apollo Smiles Clinic'), findsOneWidget);
    expect(find.textContaining('Madhapur Hitech City'), findsOneWidget);
    expect(find.textContaining('dmho_registration.png'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_view_cert_clinic_clinic-img-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_cert_image_viewer_surface')), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_cert_zoom_in_btn')));
    await tester.pumpAndSettle();
    expect(find.text('125%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('admin_cert_viewer_approve_btn')));
    await tester.pumpAndSettle();
    expect(reviewCalls.length, 2);
    expect(reviewCalls.last['entityType'], 'clinic');
    expect(reviewCalls.last['status'], 'APPROVED');
  });

  testWidgets('2. Missing/corrupt certificate shows clear error (never dummy doc), legacy account blocks Approve & sends Request Certificate Upload, and Audit Log displays reviewer details', (tester) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final List<Map<String, dynamic>> uploadRequests = [];

    ApiService.debugFetchAdminDoctorsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 2, 'pending': 2, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 1},
      'doctors': [
        {
          'id': 'doc-legacy-01',
          'name': 'Dr. Legacy Doctor',
          'specialty': 'Dental',
          'qualification': 'BDS',
          'licenseNumber': 'DCI-OLD-01',
          'phone': '9000000001',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': false,
          'isLegacyUnverified': true,
          'certificateFileName': '',
          'submittedAt': '2025-02-01T10:00:00.000Z',
          'auditHistory': [],
        },
        {
          'id': 'doc-corrupt-02',
          'name': 'Dr. Corrupt File',
          'specialty': 'Cardiology',
          'qualification': 'DM',
          'licenseNumber': 'TMC-ERR-02',
          'phone': '9000000002',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': true,
          'isLegacyUnverified': false,
          'certificateFileName': 'broken.pdf',
          'certificateMimeType': 'application/pdf',
          'submittedAt': '2026-12-01T10:00:00.000Z',
          'auditHistory': [],
        },
      ],
    };

    ApiService.debugFetchAdminClinicsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 0, 'pending': 0, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
      'clinics': [],
    };

    // Return corrupt non-PDF bytes for doc-corrupt-02
    ApiService.debugAdminFetchCertificateOverride = ({required String entityType, required String entityId}) async => {
      'success': true,
      'fileName': 'broken.pdf',
      'mimeType': 'application/pdf',
      'base64': base64Encode(utf8.encode('NOT_A_REAL_PDF_FILE')),
    };

    ApiService.debugAdminRequestCertUploadOverride = ({
      required String entityType,
      required String entityId,
      String? note,
    }) async {
      uploadRequests.add({'entityType': entityType, 'entityId': entityId, 'note': note});
      return {'success': true, 'message': 'Upload request sent.'};
    };

    ApiService.debugAdminFetchAuditHistoryOverride = ({required String entityType, required String entityId}) async => {
      'success': true,
      'auditHistory': [
        {
          'action': 'REJECTED',
          'new_status': 'REJECTED',
          'reviewer_id': 'admin-uid-99',
          'reviewer_name': 'Super Admin',
          'rejection_reason': 'Blurred registration number',
          'created_at': '2026-12-01T12:30:00.000Z',
        }
      ],
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: AdminCertificateVerificationPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Legacy account without certificate MUST have Approve disabled and show Request Certificate Upload
    final legacyApproveBtn = tester.widget<ElevatedButton>(
      find.byKey(const Key('admin_approve_doctor_doc-legacy-01')),
    );
    expect(legacyApproveBtn.onPressed, isNull);
    expect(find.byKey(const Key('admin_request_cert_doctor_doc-legacy-01')), findsOneWidget);

    // Send Request Certificate Upload
    await tester.tap(find.byKey(const Key('admin_request_cert_doctor_doc-legacy-01')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_request_upload_dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('admin_request_upload_note_field')),
      'Please upload your council registration certificate.',
    );
    await tester.tap(find.byKey(const Key('admin_confirm_request_upload_btn')));
    await tester.pumpAndSettle();

    expect(uploadRequests.length, 1);
    expect(uploadRequests.first['entityType'], 'doctor');
    expect(uploadRequests.first['entityId'], 'doc-legacy-01');
    expect(uploadRequests.first['note'], 'Please upload your council registration certificate.');

    // Corrupt PDF shows explicit error in viewer & hides Approve button (never dummy certificate)
    await tester.tap(find.byKey(const Key('admin_view_cert_doctor_doc-corrupt-02')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_cert_viewer_error')), findsOneWidget);
    expect(find.byKey(const Key('admin_cert_viewer_approve_btn')), findsNothing);
    await tester.tap(find.byKey(const Key('admin_cert_viewer_close_icon')));
    await tester.pumpAndSettle();

    // Audit Log displays Reviewer ID, Reviewer Name, Date, Status, and Rejection Reason
    await tester.tap(find.byKey(const Key('admin_audit_doctor_doc-corrupt-02')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_audit_history_dialog')), findsOneWidget);
    expect(find.textContaining('Super Admin'), findsOneWidget);
    expect(find.textContaining('admin-uid-99'), findsOneWidget);
    expect(find.textContaining('2026-12-01 12:30'), findsOneWidget);
    expect(find.textContaining('Blurred registration number'), findsOneWidget);
  });
}
