import 'package:dentaguru/core/models/medical_specialty_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/screens/admin_dashboard.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_district_reports_panel.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_patient_assignment_panel.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/patient/presentation/screens/doctor_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    ApiService.debugDeleteAdminPatientOverride = null;
    ApiService.debugUpdateAdminDoctorStatusOverride = null;
    PatientProblemService().clearSubAdminSession();
    PatientProblemService().setAdminMode(true);
  });

  tearDown(() async {
    ApiService.debugDeleteAdminPatientOverride = null;
    ApiService.debugUpdateAdminDoctorStatusOverride = null;
    await SessionService().clearSession(notifyBackend: false);
    ApiService().clearAuthToken();
  });

  group('GS Health Admin Dashboard Confirmed Issue Fixes', () {
    testWidgets(
        '1. Patient Reviews, General Settings & Role & Permissions misleading sidebar items are removed while Coordinators remains intact',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const ProviderScope(
          child: AdminWebPortalScope(
            child: MaterialApp(
              home: AdminDashboardScreen(initialTab: 0),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      // Expand Patient Operations and System Settings accordion categories
      await tester.ensureVisible(find.text('Patient Operations'));
      await tester.tap(find.text('Patient Operations'));
      await tester.pump(const Duration(milliseconds: 350));

      await tester.ensureVisible(find.text('System Settings'));
      await tester.tap(find.text('System Settings'));
      await tester.pump(const Duration(milliseconds: 350));

      // Removed misleading / unimplemented items
      expect(find.text('Patient Reviews'), findsNothing);
      expect(find.text('General Settings'), findsNothing);
      expect(find.text('Role & Permissions'), findsNothing);

      // Legitimate modules remain present and functional
      expect(find.text('Coordinators'), findsWidgets);
      expect(find.text('Districts'), findsWidgets);
      expect(find.text('Assignments & Audit'), findsWidgets);

      final coordTile = find.widgetWithText(ListTile, 'Coordinators');
      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.ensureVisible(coordTile);
      await tester.tap(coordTile);
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Coordinator Management & Permissions'), findsWidgets);

      // Unmount AdminDashboardScreen and drain any 2s session-expiry debounce timers
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets(
        '2. DoctorProfileScreen (Admin view) separates verification from profile editing and allows Main Admin Account Status update',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      PatientProblemService().clearSubAdminSession();
      PatientProblemService().setAdminMode(true);
      String? calledDocId;
      String? calledStatus;
      ApiService.debugUpdateAdminDoctorStatusOverride = (
        doctorId, {
        required String status,
        String? reason,
      }) async {
        calledDocId = doctorId;
        calledStatus = status;
        return {
          'success': true,
          'accountStatus': status,
          'message': 'Doctor account status updated to $status.',
        };
      };

      final doc = DoctorModel(
        id: 'doc-admin-1',
        userId: 'doc-user-1',
        name: 'Dr. Kavya',
        specialty: 'Endodontics',
        qualification: 'MDS',
        experienceYears: 7,
        rating: 4.8,
        reviewCount: 0,
        clinicName: 'Care Dental',
        phone: '+919876543210',
        email: 'kavya@example.com',
        status: 'Available',
        verificationStatus: 'APPROVED',
        accountStatus: 'ACTIVE',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DoctorProfileScreen(
            doctor: doc,
            isAdminView: true,
            onAdminEditDoctor: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final statusBtn = find.byKey(const Key('admin_doctor_account_status_button'));
      expect(statusBtn, findsOneWidget);
      await tester.ensureVisible(statusBtn);
      await tester.tap(statusBtn);
      await tester.pumpAndSettle();

      expect(find.textContaining('Doctor Account Status'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('SUSPENDED').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save Account Status'));
      await tester.pumpAndSettle();

      expect(calledDocId, 'doc-admin-1');
      expect(calledStatus, 'SUSPENDED');
    });

    testWidgets(
        '3. Assignments & Audit gates Reassign Doctor strictly to eligible active requests and marks direct bookings read-only',
        (tester) async {
      final service = PatientProblemService();
      service.setDoctorsForTesting([
        DoctorModel(
          id: 'doc-1',
          name: 'Dr. First',
          specialty: 'Cardiology',
          qualification: 'MD',
          experienceYears: 6,
          rating: 4.8,
          reviewCount: 10,
          clinicName: 'City Care',
          phone: '9000000011',
          email: 'doc1@test.com',
          status: 'Available',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const ['10:00 AM'],
          consultationFee: '₹500',
        ),
        DoctorModel(
          id: 'doc-2',
          name: 'Dr. Second',
          specialty: 'Cardiology',
          qualification: 'MD',
          experienceYears: 8,
          rating: 4.9,
          reviewCount: 20,
          clinicName: 'Metro Heart Clinic',
          phone: '9000000012',
          email: 'doc2@test.com',
          status: 'Available',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const ['11:00 AM'],
          consultationFee: '₹600',
        ),
      ]);
      service.setTestAssignmentHistory([
        {
          'id': 'hist-direct-1',
          'patient_id': 'pat-1',
          'patient_name': 'Direct Booking Patient',
          'doctor_id': 'doc-1',
          'doctor_name': 'Dr. First',
          'assignment_source': 'PATIENT_DIRECT_BOOKING',
          'status': 'ASSIGNED',
          'request_id': null,
          'district_name': 'Hyderabad',
          'created_at': '2026-12-15T10:00:00Z',
        },
        {
          'id': 'hist-req-1',
          'patient_id': 'pat-2',
          'patient_name': 'Ravi Kumar',
          'patient_phone': '9876543210',
          'doctor_id': 'doc-1',
          'doctor_name': 'Dr. First',
          'doctor_specialty': 'Cardiology',
          'clinic_name': 'City Care',
          'assignment_source': 'MAIN_ADMIN_ASSIGNMENT',
          'status': 'ASSIGNED',
          'request_id': 'req-ravi-1',
          'request_status': 'DENTIST_ASSIGNED',
          'problem_category': 'Chest Pain',
          'district_name': 'Hyderabad',
          'created_at': '2026-12-15T11:00:00Z',
        },
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: GsHealthPatientAssignmentPanel(
                problemService: service,
                onRefresh: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Direct booking without request_id is read-only (no fake request_id=null reassign)
      expect(
        find.text('Read-only History (Direct Patient Booking)'),
        findsOneWidget,
      );
      // Only the linked active request exposes Reassign Doctor
      expect(find.text('Reassign Doctor'), findsOneWidget);

      await tester.ensureVisible(find.text('Reassign Doctor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reassign Doctor'));
      await tester.pumpAndSettle();

      expect(find.text('Patient: Ravi Kumar'), findsOneWidget);
      final confirmBtn = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Confirm Reassignment'),
      );
      expect(confirmBtn.onPressed, isNull);
    });

    test('4. PatientService deleteAdminPatient calls DELETE /admin/patients/:id and Specialty Breakdown counts APPROVED & VERIFIED', () async {
      String? deletedPatientId;
      ApiService.debugDeleteAdminPatientOverride = (pid) async {
        deletedPatientId = pid;
        return {
          'success': true,
          'softDeleted': true,
          'deactivated': true,
          'message': 'Patient deactivated safely.',
        };
      };

      final service = PatientProblemService();
      final res = await service.deleteAdminPatient('pat-uuid-99');
      expect(deletedPatientId, 'pat-uuid-99');
      expect(res['softDeleted'], isTrue);

      service.setSpecialtiesForTesting([
        const MedicalSpecialtyModel(
          id: 'spec-1',
          code: 'ORTHO',
          name: 'Orthodontics',
          department: 'Dental',
          description: 'Braces and alignment',
        ),
      ]);
      service.setDoctorsForTesting([
        DoctorModel(
          id: 'doc-app-1',
          name: 'Dr. Approved',
          specialty: 'Orthodontics',
          qualification: 'MDS',
          experienceYears: 5,
          rating: 0,
          reviewCount: 0,
          clinicName: 'Clinic',
          phone: '9999999991',
          email: '',
          status: 'Available',
          verificationStatus: 'APPROVED',
          nextAvailableSlots: const [],
          consultationFee: '₹500',
        ),
        DoctorModel(
          id: 'doc-ver-2',
          name: 'Dr. Verified',
          specialty: 'Orthodontics',
          qualification: 'MDS',
          experienceYears: 6,
          rating: 0,
          reviewCount: 0,
          clinicName: 'Clinic',
          phone: '9999999992',
          email: '',
          status: 'Available',
          verificationStatus: 'VERIFIED',
          nextAvailableSlots: const [],
          consultationFee: '₹600',
        ),
      ]);

      final stats = service.getSpecialtyAnalyticsBreakdown();
      final ortho = stats.firstWhere((e) => e['name'] == 'Orthodontics');
      expect(ortho['totalDoctors'], 2);
      expect(ortho['verifiedDoctors'], 2);
    });

    testWidgets(
        '5. GsHealthDistrictReportsPanel renders authoritative server districtReports counts',
        (tester) async {
      final service = PatientProblemService();
      service.setDistrictReportsForTesting([
        {
          'district_id': 'dist-hyd',
          'district_name': 'Hyderabad',
          'state': 'Telangana',
          'total_patients': 42,
          'total_doctors': 11,
          'total_clinics': 5,
          'total_assignments': 18,
          'total_sub_admins': 2,
        }
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GsHealthDistrictReportsPanel(
              problemService: service,
              onRefresh: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hyderabad'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('11'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('18'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
    });
  });
}
