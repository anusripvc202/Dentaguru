import 'dart:convert';
import 'dart:typed_data';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/utils/record_file_helper.dart';
import 'package:dentaguru/core/widgets/certificate_upload_card.dart';
import 'package:dentaguru/core/widgets/verification_status_banner.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_certificate_verification_panel.dart';
import 'package:dentaguru/features/auth/presentation/widgets/gs_health_registration_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final Uint8List _samplePdfBytes = Uint8List.fromList(
  utf8.encode('%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\n%%EOF'),
);
final Uint8List _samplePngBytes = Uint8List.fromList([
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
    RecordFileHelper.testFilePickerOverride = null;
    ApiService.debugGetMyVerificationStatusOverride = null;
    ApiService.debugUploadCertificateOverride = null;
    ApiService.debugFetchAdminDoctorsVerificationOverride = null;
    ApiService.debugFetchAdminClinicsVerificationOverride = null;
    ApiService.debugAdminVerifyEntityOverride = null;
    ApiService.debugAdminFetchCertificateOverride = null;
  });

  tearDown(() {
    RecordFileHelper.testFilePickerOverride = null;
    ApiService.debugGetMyVerificationStatusOverride = null;
    ApiService.debugUploadCertificateOverride = null;
    ApiService.debugFetchAdminDoctorsVerificationOverride = null;
    ApiService.debugFetchAdminClinicsVerificationOverride = null;
    ApiService.debugAdminVerifyEntityOverride = null;
    ApiService.debugAdminFetchCertificateOverride = null;
  });

  testWidgets('1. Doctor & Clinic Registration views render mandatory Council and DM&HO certificate upload cards with preview & replace', (tester) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final pdfFile = PickedRecordFile(
      name: 'dental_council_cert.pdf',
      extension: 'PDF',
      mimeType: 'application/pdf',
      sizeBytes: _samplePdfBytes.length,
      bytes: _samplePdfBytes,
    );

    bool pickCalled = false;
    bool removeCalled = false;

    Widget buildRegView(UserRole role, {PickedRecordFile? cert, String? certErr}) {
      return ProviderScope(
        child: MaterialApp(
          home: GsHealthRegistrationView(
            formKey: GlobalKey<FormState>(),
            selectedRole: role,
            isAuthorizedAdminPortal: false,
            isOtpVerified: true,
            verifiedPhone: '9876543210',
            isRegistering: false,
            nameController: TextEditingController(text: 'Dr. Kavya Rao'),
            cityController: TextEditingController(text: 'Hyderabad'),
            stateController: TextEditingController(text: 'Telangana'),
            pincodeController: TextEditingController(text: '500034'),
            emailController: TextEditingController(),
            phoneController: TextEditingController(text: '9876543210'),
            locationController: TextEditingController(),
            licenseNoController: TextEditingController(text: 'DCI-9910'),
            qualificationController: TextEditingController(text: 'MDS'),
            clinicNameController: TextEditingController(text: 'Lotus Dental Hospital'),
            clinicAddressController: TextEditingController(text: 'Jubilee Hills'),
            experienceController: TextEditingController(text: '8'),
            adminEmployeeIdController: TextEditingController(),
            adminDeptController: TextEditingController(),
            selectedAdminRoleType: 'Admin',
            selectedSpecialty: 'Orthodontics',
            specialtyOptions: const ['Orthodontics', 'Cardiology'],
            selectedLanguages: const {'English'},
            selectedLatitude: 17.43,
            selectedLongitude: 78.40,
            selectedMapLocationName: 'Jubilee Hills',
            pickedImageBytes: null,
            pickedImageName: null,
            mobileOtpSectionBuilder: () => const SizedBox.shrink(),
            onRoleSelected: (_) {},
            onLanguageToggled: (_) {},
            onAdminRoleTypeChanged: (_) {},
            onSpecialtyChanged: (_) {},
            onPickImage: () {},
            onOpenMapPicker: () {},
            onContinuePressed: () {},
            onUseAnotherNumber: () {},
            onOpenAdminSignIn: () {},
            pickedCertificateFile: cert,
            certificateErrorText: certErr,
            onPickCertificate: () => pickCalled = true,
            onRemoveCertificate: () => removeCalled = true,
          ),
        ),
      );
    }

    // Doctor registration shows Dental Council Registration Certificate + Required badge + error when missing
    final docFormKey = GlobalKey<FormState>();
    final emptyPinCtrl = TextEditingController(text: '');
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: GsHealthRegistrationView(
            formKey: docFormKey,
            selectedRole: UserRole.dentist,
            isAuthorizedAdminPortal: false,
            isOtpVerified: true,
            verifiedPhone: '9876543210',
            isRegistering: false,
            nameController: TextEditingController(text: 'Dr. Kavya Rao'),
            cityController: TextEditingController(text: 'Hyderabad'),
            stateController: TextEditingController(text: 'Telangana'),
            pincodeController: emptyPinCtrl,
            emailController: TextEditingController(),
            phoneController: TextEditingController(text: '9876543210'),
            locationController: TextEditingController(),
            licenseNoController: TextEditingController(text: 'DCI-9910'),
            qualificationController: TextEditingController(text: 'MDS'),
            clinicNameController: TextEditingController(text: 'Lotus Dental Hospital'),
            clinicAddressController: TextEditingController(text: 'Jubilee Hills'),
            experienceController: TextEditingController(text: '8'),
            adminEmployeeIdController: TextEditingController(),
            adminDeptController: TextEditingController(),
            selectedAdminRoleType: 'Admin',
            selectedSpecialty: 'Orthodontics',
            specialtyOptions: const ['Orthodontics', 'Cardiology'],
            selectedLanguages: const {'English'},
            selectedLatitude: 17.43,
            selectedLongitude: 78.40,
            selectedMapLocationName: 'Jubilee Hills',
            pickedImageBytes: null,
            pickedImageName: null,
            mobileOtpSectionBuilder: () => const SizedBox.shrink(),
            onRoleSelected: (_) {},
            onLanguageToggled: (_) {},
            onAdminRoleTypeChanged: (_) {},
            onSpecialtyChanged: (_) {},
            onPickImage: () {},
            onOpenMapPicker: () {},
            onContinuePressed: () {},
            onUseAnotherNumber: () {},
            onOpenAdminSignIn: () {},
            pickedCertificateFile: null,
            certificateErrorText: 'Certificate is mandatory',
            onPickCertificate: () => pickCalled = true,
            onRemoveCertificate: () => removeCalled = true,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // Verify Pincode is mandatory on Doctor registration form
    expect(find.text('PINCODE *'), findsOneWidget);
    expect(find.text('PINCODE (OPTIONAL)'), findsNothing);
    expect(docFormKey.currentState!.validate(), isFalse);
    await tester.pump();
    expect(find.text('Please enter 6-digit pincode'), findsOneWidget);

    expect(find.byKey(const Key('reg_doctor_cert_upload_card')), findsOneWidget);
    expect(find.text('Dental Council Registration Certificate'), findsOneWidget);
    expect(find.text('Certificate is mandatory'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('reg_doctor_cert_pick_button')));
    await tester.tap(find.byKey(const Key('reg_doctor_cert_pick_button')));
    expect(pickCalled, isTrue);

    // With uploaded PDF file: shows filename, Replace Document, and Remove buttons
    await tester.pumpWidget(buildRegView(UserRole.dentist, cert: pdfFile));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.textContaining('dental_council_cert.pdf'), findsOneWidget);
    expect(find.text('Replace Document'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('reg_doctor_cert_remove_button')));
    await tester.tap(find.byKey(const Key('reg_doctor_cert_remove_button')));
    expect(removeCalled, isTrue);

    // Clinic registration shows DM&HO Registration Certificate + Admin approval notice
    await tester.pumpWidget(buildRegView(UserRole.clinic, cert: pdfFile));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byKey(const Key('reg_clinic_cert_upload_card')), findsOneWidget);
    expect(find.text('DM&HO Registration Certificate'), findsOneWidget);
    expect(find.byKey(const Key('reg_clinic_review_note')), findsOneWidget);
  });

  testWidgets('2. Admin Certificate Verification Panel displays separate Doctor & Clinic sections with View, Approve, Reject (mandatory reason), and Audit Log', (tester) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final List<Map<String, dynamic>> reviewCalls = [];

    ApiService.debugFetchAdminDoctorsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 2, 'pending': 2, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 1},
      'doctors': [
        {
          'id': 'doc-v-1',
          'name': 'Dr. Kavya Rao',
          'specialty': 'Orthodontics',
          'qualification': 'MDS Orthodontics',
          'licenseNumber': 'DCI-2026-881',
          'phone': '9111100001',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': true,
          'isLegacyUnverified': false,
          'certificateFileName': 'dci_registration.pdf',
          'certificateMimeType': 'application/pdf',
          'submittedAt': '2026-12-01T10:00:00.000Z',
          'auditHistory': [
            {'action': 'SUBMITTED', 'reviewerName': 'Dr. Kavya Rao', 'createdAt': '2026-12-01T10:00:00.000Z'}
          ],
        },
        {
          'id': 'doc-legacy-1',
          'name': 'Dr. Legacy Account',
          'specialty': 'General Medicine',
          'qualification': 'MBBS',
          'licenseNumber': 'OLD-1001',
          'phone': '9777700001',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': false,
          'isLegacyUnverified': true,
          'certificateFileName': '',
          'submittedAt': '2025-05-01T10:00:00.000Z',
          'auditHistory': [],
        }
      ],
    };

    ApiService.debugFetchAdminClinicsVerificationOverride = ({String? status}) async => {
      'success': true,
      'summary': {'total': 1, 'pending': 1, 'resubmitted': 0, 'approved': 0, 'rejected': 0, 'missingCertificate': 0},
      'clinics': [
        {
          'id': 'clinic-v-1',
          'clinicName': 'Lotus Dental Hospital',
          'clinicAddress': 'Jubilee Hills Road 36, Hyderabad',
          'phone': '9222200001',
          'verificationStatus': 'PENDING_VERIFICATION',
          'statusLabel': 'Pending Verification',
          'hasCertificate': true,
          'isLegacyUnverified': false,
          'certificateFileName': 'dmho_cert.png',
          'certificateMimeType': 'image/png',
          'submittedAt': '2026-12-01T10:05:00.000Z',
          'auditHistory': [],
        }
      ],
    };

    ApiService.debugAdminFetchCertificateOverride = ({required String entityType, required String entityId}) async => {
      'success': true,
      'fileName': entityType == 'clinic' ? 'dmho_cert.png' : 'dci_registration.pdf',
      'mimeType': entityType == 'clinic' ? 'image/png' : 'application/pdf',
      'base64': base64Encode(entityType == 'clinic' ? _samplePngBytes : _samplePdfBytes),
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
      return {'success': true, 'message': 'Updated to $status'};
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: AdminCertificateVerificationPanel(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Doctor Certificate Verification displays both new & legacy unverified doctor details
    expect(find.text('Dr. Kavya Rao'), findsOneWidget);
    expect(find.textContaining('DCI-2026-881'), findsOneWidget);
    expect(find.text('Dr. Legacy Account'), findsOneWidget);
    expect(find.textContaining('Existing account without uploaded'), findsOneWidget);
    expect(find.byKey(const Key('admin_request_cert_doctor_doc-legacy-1')), findsOneWidget);

    // View Certificate opens secure preview modal
    await tester.tap(find.byKey(const Key('admin_view_cert_doctor_doc-v-1')));
    await tester.pumpAndSettle();
    expect(find.text('dci_registration.pdf'), findsWidgets);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Reject requires mandatory reason
    await tester.tap(find.byKey(const Key('admin_reject_doctor_doc-v-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('admin_confirm_reject_btn')));
    await tester.pump();
    expect(find.text('Rejection reason is required.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('admin_reject_reason_field')), 'Seal not legible');
    await tester.tap(find.byKey(const Key('admin_confirm_reject_btn')));
    await tester.pumpAndSettle();

    expect(reviewCalls.length, 1);
    expect(reviewCalls.first['entityType'], 'doctor');
    expect(reviewCalls.first['status'], 'REJECTED');
    expect(reviewCalls.first['rejectionReason'], 'Seal not legible');

    // Switch to Clinic Certificate Verification section & Approve clinic DM&HO certificate
    await tester.tap(find.byKey(const Key('admin_verify_clinics_tab')));
    await tester.pumpAndSettle();

    expect(find.text('Lotus Dental Hospital'), findsOneWidget);
    expect(find.textContaining('Jubilee Hills Road 36'), findsOneWidget);
    expect(find.textContaining('dmho_cert.png'), findsOneWidget);

    // Clicking Approve before inspecting prompts Admin to inspect the uploaded DM&HO certificate first
    await tester.tap(find.byKey(const Key('admin_approve_clinic_clinic-v-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_inspect_before_approve_dialog')), findsOneWidget);

    // Open certificate from prompt and approve directly inside viewer after inspecting
    await tester.tap(find.byKey(const Key('admin_inspect_before_approve_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('admin_cert_viewer_dialog')), findsOneWidget);
    expect(find.byKey(const Key('admin_cert_image_viewer_surface')), findsOneWidget);
    await tester.tap(find.byKey(const Key('admin_cert_viewer_approve_btn')));
    await tester.pumpAndSettle();

    expect(reviewCalls.length, 2);
    expect(reviewCalls.last['entityType'], 'clinic');
    expect(reviewCalls.last['entityId'], 'clinic-v-1');
    expect(reviewCalls.last['status'], 'APPROVED');
  });

  testWidgets('3. VerificationStatusBanner displays Rejection Reason and allows re-uploading corrected certificate transitioning to Resubmitted', (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? uploadedFileName;

    ApiService.debugGetMyVerificationStatusOverride = () async => {
      'success': true,
      'verification': {
        'verificationStatus': 'REJECTED',
        'rejectionReason': 'DM&HO certificate registration number is expired',
        'certificateFileName': 'old_dmho.pdf',
        'hasCertificate': true,
      }
    };

    RecordFileHelper.testFilePickerOverride = () async => PickedRecordFile(
      name: 'renewed_dmho_2026.pdf',
      extension: 'PDF',
      mimeType: 'application/pdf',
      sizeBytes: _samplePdfBytes.length,
      bytes: _samplePdfBytes,
    );

    ApiService.debugUploadCertificateOverride = ({
      required String entityType,
      required String entityId,
      required String base64File,
      required String fileName,
      required String mimeType,
      String? certificateType,
    }) async {
      uploadedFileName = fileName;
      return {
        'success': true,
        'message': 'Corrected DM&HO certificate resubmitted.',
        'verification': {
          'verificationStatus': 'RESUBMITTED',
          'rejectionReason': '',
          'certificateFileName': fileName,
          'hasCertificate': true,
        }
      };
    };

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: VerificationStatusBanner(
                entityType: 'clinic',
                entityId: 'clinic-v-1',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Displays Rejected banner & exact Admin rejection reason
    expect(find.text('Certificate Rejected — Re-upload Required'), findsOneWidget);
    expect(find.textContaining('DM&HO certificate registration number is expired'), findsOneWidget);

    // Open Re-upload sheet, pick renewed PDF, and submit
    await tester.tap(find.byKey(const Key('verification_reupload_button_clinic')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('reupload_clinic_cert_pick_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('renewed_dmho_2026.pdf'), findsOneWidget);

    await tester.tap(find.byKey(const Key('reupload_clinic_submit_btn')));
    await tester.pumpAndSettle();

    expect(uploadedFileName, 'renewed_dmho_2026.pdf');
    expect(find.text('Certificate Resubmitted — Awaiting Admin Approval'), findsOneWidget);
  });
}
