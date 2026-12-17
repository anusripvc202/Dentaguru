import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin_web/presentation/screens/admin_web_coordinator_shell_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const secureChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  late List<Map<String, dynamic>> rawPatients;
  late List<Map<String, dynamic>> rawRequests;
  late List<Map<String, dynamic>> rawDoctors;
  late List<Map<String, dynamic>> rawClinics;
  late List<Map<String, dynamic>> rawAppointments;

  Future<void> seedCoordinatorSession({
    List<Map<String, dynamic>>? assignedDistricts,
    List<String>? permissions,
    List<Map<String, dynamic>>? requestsOverride,
  }) async {
    final districts = assignedDistricts ??
        [
          {'id': 'dist-khammam', 'name': 'Khammam', 'state': 'Telangana'},
        ];
    final perms = permissions ??
        [
          'PATIENT_VIEW',
          'PROBLEM_VIEW',
          'PROBLEM_UPDATE',
          'ASSIGNMENT_VIEW',
          'ASSIGNMENT_CREATE',
          'REFERRAL_VIEW',
          'DENTIST_VIEW',
          'CLINIC_VIEW',
          'APPOINTMENT_VIEW',
          'REPORT_VIEW',
        ];

    if (requestsOverride != null) {
      rawRequests = requestsOverride;
    }

    await SessionService().saveSession(
      userId: 'coord-khammam-1',
      name: 'Khammam Coordinator',
      email: 'coord.khammam@gshealth.com',
      phone: '9000000022',
      role: 'Sub-Admin',
      token: 'jwt-coord-test-token',
    );

    final svc = PatientProblemService();
    svc.setSubAdminSession(
      id: 'coord-khammam-1',
      name: 'Khammam Coordinator',
      email: 'coord.khammam@gshealth.com',
      phone: '9000000022',
      permissions: perms,
      assignedDistricts: districts,
    );
    await svc.syncAllDataFromApi(forceRefresh: true);
    svc.addTestDoctor(
      DoctorModel(
        id: 'doc-khm-1',
        userId: 'usr-doc-khm-1',
        name: 'Dr. Priya Nair',
        specialty: 'Endodontist',
        qualification: 'BDS, MDS',
        experienceYears: 8,
        rating: 4.8,
        reviewCount: 42,
        clinicName: 'GS Dental Khammam',
        phone: '9888888888',
        email: 'priya.nair@gshealth.com',
        status: 'Available',
        verificationStatus: 'VERIFIED',
        consultationFee: '₹500',
        city: 'Khammam',
        state: 'Telangana',
        pincode: '507001',
        clinicAddress: 'Station Road, Khammam',
        nextAvailableSlots: const ['10:00 AM', '03:00 PM'],
      ),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureChannel, (MethodCall call) async {
      return null;
    });

    rawPatients = [
      {
        'id': 'pat-khm-1',
        'name': 'Ramesh Khammam',
        'email': 'ramesh@example.com',
        'phone': '9111111111',
        'role': 'Patient',
        'state': 'Telangana',
        'district': 'Khammam',
        'districtId': 'dist-khammam',
        'city': 'Khammam',
        'pincode': '507001',
        'districtIdentificationStatus': 'IDENTIFIED',
      },
      {
        'id': 'pat-other-1',
        'name': 'Suresh Warangal',
        'email': 'suresh@example.com',
        'phone': '9222222222',
        'role': 'Patient',
        'state': 'Telangana',
        'district': 'Warangal',
        'districtId': 'dist-warangal',
        'city': 'Warangal',
        'pincode': '506001',
        'districtIdentificationStatus': 'IDENTIFIED',
      },
    ];

    rawRequests = [
      {
        'id': 'req-khm-waiting',
        'patient_id': 'pat-khm-1',
        'patientName': 'Ramesh Khammam',
        'patientPhone': '9111111111',
        'state': 'Telangana',
        'district': 'Khammam',
        'districtId': 'dist-khammam',
        'city': 'Khammam',
        'pincode': '507001',
        'problemCategory': 'Dental Pain',
        'problemDescription': 'Severe lower molar pain',
        'status': 'SUBMITTED',
        'created_at': '2026-12-10T09:00:00Z',
      },
      {
        'id': 'req-khm-assigned',
        'patient_id': 'pat-khm-1',
        'patientName': 'Ramesh Khammam',
        'patientPhone': '9111111111',
        'state': 'Telangana',
        'district': 'Khammam',
        'districtId': 'dist-khammam',
        'city': 'Khammam',
        'pincode': '507001',
        'problemCategory': 'Root Canal',
        'problemDescription': 'Follow-up root canal evaluation',
        'status': 'ASSIGNED',
        'assigned_doctor_id': 'doc-khm-1',
        'assigned_doctor_name': 'Dr. Priya Nair',
        'assigned_doctor_specialty': 'Endodontist',
        'assigned_doctor_clinic': 'GS Dental Khammam',
        'created_at': '2026-12-10T10:00:00Z',
      },
      {
        'id': 'req-other-district',
        'patient_id': 'pat-other-1',
        'patientName': 'Suresh Warangal',
        'patientPhone': '9222222222',
        'state': 'Telangana',
        'district': 'Warangal',
        'districtId': 'dist-warangal',
        'city': 'Warangal',
        'pincode': '506001',
        'problemCategory': 'Checkup',
        'problemDescription': 'Should be filtered out of Khammam',
        'status': 'SUBMITTED',
        'created_at': '2026-12-10T11:00:00Z',
      },
    ];

    rawDoctors = [
      {
        'id': 'doc-khm-1',
        'name': 'Dr. Priya Nair',
        'speciality': 'Endodontist',
        'clinic_name': 'GS Dental Khammam',
        'city': 'Khammam',
        'state': 'Telangana',
        'pincode': '507001',
        'phone': '9888888888',
        'availability_status': 'Available',
        'verification_status': 'VERIFIED',
      },
    ];

    rawClinics = [
      {
        'id': 'clinic-1',
        'clinic_name': 'GS Dental Khammam',
        'name': 'GS Dental Khammam',
        'city': 'Khammam',
        'location': 'Khammam',
        'address': 'Station Road, Khammam',
      },
      {
        'id': 'clinic-2',
        'clinic_name': 'Warangal Smile Center',
        'name': 'Warangal Smile Center',
        'city': 'Warangal',
        'location': 'Warangal',
        'address': 'Hanamkonda Road, Warangal',
      },
    ];

    rawAppointments = [
      {
        'id': 'appt-1',
        'patient_id': 'pat-khm-1',
        'patient_name': 'Ramesh Khammam',
        'patient_phone': '9111111111',
        'patient_district_id': 'dist-khammam',
        'patient_district': 'Khammam',
        'patient_city': 'Khammam',
        'patient_state': 'Telangana',
        'patient_pincode': '507001',
        'dentist_id': 'doc-khm-1',
        'dentist_name': 'Dr. Priya Nair',
        'clinic_name': 'GS Dental Khammam',
        'appointment_date': '2026-12-18',
        'time_slot': '10:30 AM',
        'status': 'CONFIRMED',
      },
    ];

    ApiService.debugAdminAppointmentsOverride = () async => rawAppointments;
    ApiService.debugFetchClinicsOverride = () async => rawClinics;
    ApiService.debugFetchDentistsOverride = ({
      String? city,
      String? pincode,
      String? state,
      String? specialty,
      String? language,
      List<String>? languages,
      String? search,
      String? availability,
      bool includeUnavailable = false,
    }) async =>
        rawDoctors;
    ApiService.debugFetchSubAdminsOverride = () async => [];
    ApiService.debugFetchPatientsOverride =
        ({String? search, String? state, String? districtId}) async {
      final svc = PatientProblemService();
      if (!svc.isSubAdminMode) return rawPatients;
      final allowedIds = svc.subAdminAssignedDistrictIds;
      return rawPatients.where((p) {
        final dId = (p['districtId'] ?? '').toString().toLowerCase();
        return dId.isNotEmpty && allowedIds.contains(dId);
      }).toList();
    };
    ApiService.debugFetchAdminProblemRequestsOverride =
        ({String? status}) async => rawRequests;
    ApiService.debugAdminReferralsOverride = () async => {
          'success': true,
          'referrals': [],
        };

    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugAdminAppointmentsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchSubAdminsOverride = null;
    ApiService.debugFetchPatientsOverride = null;
    ApiService.debugFetchAdminProblemRequestsOverride = null;
    ApiService.debugAdminReferralsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  Widget buildTestApp() {
    return const ProviderScope(
      child: MaterialApp(
        home: AdminWebCoordinatorShellScreen(enableAutoSync: false),
      ),
    );
  }

  Future<void> pumpAtSize(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(buildTestApp());
    await tester.pumpAndSettle();
  }

  for (final entry in <String, Size>{
    '1366x768 (Laptop)': const Size(1366, 768),
    '1440x900 (Desktop)': const Size(1440, 900),
    '1920x1080 (Full HD)': const Size(1920, 1080),
    '768x1024 (Tablet)': const Size(768, 1024),
  }.entries) {
    testWidgets(
        'Renders Coordinator Dashboard cleanly at ${entry.key} with zero clipping',
        (tester) async {
      await seedCoordinatorSession();
      await pumpAtSize(tester, entry.value);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('coordinator_web_desktop_shell')),
          findsOneWidget);
      expect(find.byKey(const Key('coordinator_web_header')), findsOneWidget);
      expect(find.text('Coordinator Dashboard'), findsWidgets);

      // Verify all 10 district KPI cards render and stay strictly inside viewport width
      const statKeys = [
        'coordinator_stat_patients',
        'coordinator_stat_doctors',
        'coordinator_stat_clinics',
        'coordinator_stat_appointments',
        'coordinator_stat_referrals',
        'coordinator_stat_pending_requests',
        'coordinator_stat_assigned_requests',
        'coordinator_stat_completed_consultations',
        'coordinator_stat_unresolved_requests',
        'coordinator_stat_recent_assignments',
      ];
      for (final k in statKeys) {
        final finder = find.byKey(Key(k));
        expect(finder, findsOneWidget, reason: 'Missing stat card $k');
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(0),
            reason: '$k clipped on left');
        expect(rect.right, lessThanOrEqualTo(entry.value.width + 0.5),
            reason: '$k clipped on right at ${entry.key}');
      }

      // Verify Requests Overview 4 buckets render
      expect(find.byKey(const Key('coordinator_web_requests_overview')),
          findsOneWidget);
      expect(find.byKey(const Key('coordinator_bucket_new')), findsOneWidget);
      expect(
          find.byKey(const Key('coordinator_bucket_waiting')), findsOneWidget);
      expect(
          find.byKey(const Key('coordinator_bucket_assigned')), findsOneWidget);
      expect(
          find.byKey(const Key('coordinator_bucket_resolved')), findsOneWidget);

      // Verify Tablet shows menu button and Desktop shows sidebar nav directly
      if (entry.value.width < 1024) {
        expect(find.byKey(const Key('coordinator_web_tablet_menu_btn')),
            findsOneWidget);
      } else {
        expect(find.byKey(const Key('coordinator_nav_overview')),
            findsOneWidget);
        expect(find.byKey(const Key('coordinator_nav_requests')),
            findsOneWidget);
        expect(
            find.byKey(const Key('coordinator_nav_doctors')), findsOneWidget);
        expect(
            find.byKey(const Key('coordinator_nav_patients')), findsOneWidget);
        expect(find.byKey(const Key('coordinator_nav_notifications')),
            findsOneWidget);
        expect(
            find.byKey(const Key('coordinator_nav_profile')), findsOneWidget);
      }
    });
  }

  testWidgets(
      'Preserves district scoping, navigation, unread notifications, and empty waiting state',
      (tester) async {
    await seedCoordinatorSession(requestsOverride: []);
    PatientProblemService().addNotification(
      recipientRole: 'Sub-Admin',
      recipientId: 'coord-khammam-1',
      title: 'District Update',
      message: 'New clinic verified in Khammam.',
    );

    await pumpAtSize(tester, const Size(1440, 900));

    // Assigned district visible prominently
    expect(find.textContaining('Khammam (Telangana)'), findsWidgets);

    // Compact empty state when 0 waiting requests
    expect(find.byKey(const Key('coordinator_waiting_compact_empty')),
        findsOneWidget);

    // Unread notification badge shows 1
    expect(
        find.byKey(const Key('coordinator_web_unread_badge')), findsOneWidget);

    // Navigate to Patients and confirm district scoping (Khammam shown, Warangal excluded)
    await tester.tap(find.byKey(const Key('coordinator_nav_patients')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coordinator_web_patients_view')),
        findsOneWidget);
    expect(find.text('Ramesh Khammam'), findsOneWidget);
    expect(find.text('Suresh Warangal'), findsNothing);

    // Navigate to Doctors and verify doctor & clinic list
    await tester.tap(find.byKey(const Key('coordinator_nav_doctors')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('coordinator_web_doctors_view')), findsOneWidget);
    expect(find.text('Dr. Priya Nair'), findsOneWidget);
    expect(find.text('GS Dental Khammam'), findsOneWidget);

    // Navigate to Clinics and verify strict district scoping (Khammam clinic shown, Warangal clinic excluded)
    await tester.tap(find.byKey(const Key('coordinator_nav_clinics')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('coordinator_web_clinics_view')), findsOneWidget);
    expect(find.text('GS Dental Khammam'), findsOneWidget);
    expect(find.text('Warangal Smile Center'), findsNothing);

    // Navigate to Notifications and test Mark all read
    await tester.tap(find.byKey(const Key('coordinator_nav_notifications')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coordinator_web_notifications_view')),
        findsOneWidget);
    expect(find.text('District Update'), findsOneWidget);
    await tester.tap(find.byKey(const Key('coordinator_web_mark_all_read_btn')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('coordinator_web_unread_badge')), findsNothing);

    // Navigate to Profile and verify coordinator details + assigned district
    await tester.tap(find.byKey(const Key('coordinator_nav_profile')));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const Key('coordinator_web_profile_view')), findsOneWidget);
    expect(find.text('Khammam Coordinator'), findsWidgets);
    expect(find.text('coord.khammam@gshealth.com'), findsWidgets);
  });

  testWidgets('Requests navigation and Assign Doctor modal work',
      (tester) async {
    await seedCoordinatorSession();
    await pumpAtSize(tester, const Size(1440, 900));

    await tester.tap(find.byKey(const Key('coordinator_nav_requests')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('coordinator_web_requests_view')),
        findsOneWidget);
    expect(find.text('Severe lower molar pain'), findsOneWidget);
    expect(find.text('Should be filtered out of Khammam'), findsNothing);

    // Open Assign Doctor modal
    await tester.tap(find.text('Assign Doctor').first);
    await tester.pumpAndSettle();
    expect(find.text('Assign Doctor to Patient'), findsOneWidget);
    expect(find.text('Dr. Priya Nair'), findsWidgets);
  });
}
