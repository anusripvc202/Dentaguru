import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_certificate_verification_panel.dart';

void main() {
  final samplePdfBase64 = base64Encode(
    utf8.encode(
      '%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'
      '2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n'
      '3 0 obj\n<< /Type /Page /Parent 2 0 R >>\nendobj\n%%EOF',
    ),
  );

  tearDown(() {
    ApiService.debugFetchAdminDoctorsVerificationOverride = null;
    ApiService.debugFetchAdminClinicsVerificationOverride = null;
    ApiService.debugAdminFetchCertificateOverride = null;
    ApiService.debugAdminVerifyEntityOverride = null;
  });

  testWidgets(
    'Admin Approve immediately transitions doctor to Approved, removes from Pending, disables duplicate clicks, and persists across rebuild/reload',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // Authoritative in-memory staging-like DB state
      final doctorsDb = <Map<String, dynamic>>[
        {
          'id': 'doc-jai-1',
          'name': 'Dr. jai',
          'specialty': 'Cardiology',
          'qualification': 'MBBS, MD, DM (Cardiology)',
          'licenseNumber': 'MED-LIC-001',
          'clinicPhoneFormatted': '+91 8985732912',
          'personalPhoneFormatted': '+91 8985732911',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'isApproved': false,
          'hasCertificate': true,
          'certificateFileName': 'Dentaguru.pdf',
          'certificateMimeType': 'application/pdf',
          'submittedAt': '2026-12-04T09:29:41.404Z',
        },
        {
          'id': 'doc-pending-2',
          'name': 'Dr. Stay Pending',
          'specialty': 'Dental',
          'qualification': 'BDS',
          'licenseNumber': 'DEN-LIC-002',
          'clinicPhoneFormatted': '+91 9000012345',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'isApproved': false,
          'hasCertificate': true,
          'certificateFileName': 'cert2.pdf',
          'certificateMimeType': 'application/pdf',
          'submittedAt': '2026-12-04T09:30:00.000Z',
        },
      ];

      int approveApiCalls = 0;
      int callbackCount = 0;
      Completer<Map<String, dynamic>>? pendingApproveCompleter;

      Map<String, dynamic> buildSummary() {
        int pending = 0;
        int approved = 0;
        int rejected = 0;
        for (final d in doctorsDb) {
          final st = d['verificationStatus'];
          if (st == 'APPROVED') {
            approved++;
          } else if (st == 'REJECTED') {
            rejected++;
          } else {
            pending++;
          }
        }
        return {
          'total': doctorsDb.length,
          'pending': pending,
          'resubmitted': 0,
          'approved': approved,
          'rejected': rejected,
          'missingCertificate': 0,
        };
      }

      ApiService.debugFetchAdminDoctorsVerificationOverride = ({String? status}) async {
        return {
          'success': true,
          'doctors': doctorsDb.map((d) => Map<String, dynamic>.from(d)).toList(),
          'summary': buildSummary(),
        };
      };
      ApiService.debugFetchAdminClinicsVerificationOverride = ({String? status}) async {
        return {'success': true, 'clinics': const [], 'summary': {'total': 0, 'pending': 0, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0}};
      };
      ApiService.debugAdminFetchCertificateOverride = ({required String entityType, required String entityId}) async {
        return {
          'success': true,
          'fileName': 'Dentaguru.pdf',
          'mimeType': 'application/pdf',
          'base64': samplePdfBase64,
        };
      };
      ApiService.debugAdminVerifyEntityOverride = ({
        required String entityType,
        required String entityId,
        required String status,
        String? rejectionReason,
      }) {
        approveApiCalls++;
        pendingApproveCompleter = Completer<Map<String, dynamic>>();
        return pendingApproveCompleter!.future;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminCertificateVerificationPanel(
              onVerificationChanged: () => callbackCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Pending filter: both doctors visible
      await tester.tap(find.byKey(const Key('admin_verify_filter_PENDING_VERIFICATION')));
      await tester.pumpAndSettle();
      expect(find.text('Dr. jai'), findsOneWidget);
      expect(find.text('Pending (2)'), findsOneWidget);
      expect(find.text('Approved (0)'), findsOneWidget);

      // View certificate first (mandatory inspection guard)
      await tester.tap(find.byKey(const Key('admin_view_cert_doctor_doc-jai-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin_cert_viewer_dialog')), findsOneWidget);

      // Tap Approve inside viewer — verify loading spinner & duplicate click protection
      final viewerApproveBtn = find.byKey(const Key('admin_cert_viewer_approve_btn'));
      await tester.tap(viewerApproveBtn);
      await tester.pump();
      expect(find.descendant(of: viewerApproveBtn, matching: find.text('Approving...')), findsOneWidget);
      // Repeated click while in flight is ignored
      await tester.tap(viewerApproveBtn, warnIfMissed: false);
      await tester.pump();
      expect(approveApiCalls, 1);

      // Complete backend approval with confirmed APPROVED DB record
      doctorsDb[0]['verificationStatus'] = 'APPROVED';
      doctorsDb[0]['statusLabel'] = 'Approved';
      doctorsDb[0]['isApproved'] = true;
      pendingApproveCompleter!.complete({
        'success': true,
        'message': 'Doctor verification status updated to Approved.',
        'verificationStatus': 'APPROVED',
        'statusLabel': 'Approved',
        'doctor': Map<String, dynamic>.from(doctorsDb[0]),
      });
      await tester.pumpAndSettle();

      // Immediately removed from Pending filter and counts updated
      expect(find.text('Dr. jai'), findsNothing);
      expect(find.text('Pending (1)'), findsOneWidget);
      expect(find.text('Approved (1)'), findsOneWidget);
      expect(callbackCount, 1);

      // Switch to Approved filter: Dr. jai is shown with Approved status
      await tester.tap(find.byKey(const Key('admin_verify_filter_APPROVED')));
      await tester.pumpAndSettle();
      expect(find.text('Dr. jai'), findsOneWidget);
      expect(find.text('Approved'), findsWidgets);

      // Simulate navigate away & return / app restart (unmount and mount fresh panel)
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Other Screen'))));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AdminCertificateVerificationPanel()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pending (1)'), findsOneWidget);
      expect(find.text('Approved (1)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin_verify_filter_APPROVED')));
      await tester.pumpAndSettle();
      expect(find.text('Dr. jai'), findsOneWidget);
    },
  );

  testWidgets(
    'Failed backend approval keeps doctor Pending Verification and shows real error message',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final doctorsDb = <Map<String, dynamic>>[
        {
          'id': 'doc-fail-1',
          'name': 'Dr. Fail Test',
          'specialty': 'Neurology',
          'qualification': 'MD',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'isApproved': false,
          'hasCertificate': true,
          'certificateFileName': 'cert.pdf',
          'certificateMimeType': 'application/pdf',
        },
      ];

      ApiService.debugFetchAdminDoctorsVerificationOverride = ({String? status}) async => {
            'success': true,
            'doctors': doctorsDb,
            'summary': {'total': 1, 'pending': 1, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
          };
      ApiService.debugFetchAdminClinicsVerificationOverride = ({String? status}) async => {
            'success': true,
            'clinics': const [],
            'summary': {'total': 0, 'pending': 0, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
          };
      ApiService.debugAdminFetchCertificateOverride = ({required String entityType, required String entityId}) async => {
            'success': true,
            'fileName': 'cert.pdf',
            'mimeType': 'application/pdf',
            'base64': samplePdfBase64,
          };
      ApiService.debugAdminVerifyEntityOverride = ({
        required String entityType,
        required String entityId,
        required String status,
        String? rejectionReason,
      }) async => {
            'success': false,
            'message': 'Database did not persist the updated doctor verification status.',
          };

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AdminCertificateVerificationPanel()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('admin_view_cert_doctor_doc-fail-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin_cert_viewer_approve_btn')));
      await tester.pumpAndSettle();

      // Error message shown and doctor remains Pending Verification
      expect(find.textContaining('Database did not persist'), findsOneWidget);
      expect(find.text('Pending Verification'), findsOneWidget);
      expect(find.text('Pending (1)'), findsOneWidget);
      expect(find.text('Approved (0)'), findsOneWidget);
    },
  );
}
