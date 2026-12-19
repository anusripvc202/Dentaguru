import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/admin/presentation/screens/admin_dashboard.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_admin_overview.dart';
import 'package:dentaguru/features/admin_web/admin_web_metrics_service.dart';
import 'package:dentaguru/features/admin_web/admin_web_portal_scope.dart';
import 'package:dentaguru/features/admin_web/presentation/widgets/admin_web_overview_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugFetchAdminDentistsOverride = null;
    ApiService.debugAdminAppointmentsOverride = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    AdminWebMetricsService.debugFetchMetricsOverride = null;
    AdminWebMetricsService().reset(notify: false);
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchAdminDentistsOverride = null;
    ApiService.debugAdminAppointmentsOverride = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    AdminWebMetricsService.debugFetchMetricsOverride = null;
    AdminWebMetricsService().reset(notify: false);
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  test('syncDoctorsFromApi preserves multiple doctors sharing the same public clinic phone while deduping canonical IDs', () async {
    ApiService.debugFetchAdminDentistsOverride = () async => [
          // 4 distinct doctors sharing GLS Dental clinic phone 9550686566
          {'id': 'doc-gls-1', 'user_id': 'u-gls-1', 'name': 'Dr. Sana', 'speciality': 'General Dentistry', 'phone': '+91 9550686566', 'clinicName': 'GLS DENTAL', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          {'id': 'doc-gls-2', 'user_id': 'u-gls-2', 'name': 'Dr. Vijayalaxmi', 'speciality': 'General Dentistry', 'phone': '+91 9550686566', 'clinicName': 'GLS DENTAL', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          {'id': 'doc-gls-3', 'user_id': 'u-gls-3', 'name': 'Dr. Preetham', 'speciality': 'Dentistry', 'phone': '+91 9550686566', 'clinicName': 'GLS DENTAL', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          {'id': 'doc-gls-4', 'user_id': 'u-gls-4', 'name': 'Dr. G Pradeep', 'speciality': 'General Dentistry', 'phone': '+91 9550686566', 'clinicName': 'GLS DENTAL', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          // Exact duplicate row (same id & user_id) must still be deduped
          {'id': 'doc-gls-4', 'user_id': 'u-gls-4', 'name': 'Dr. G Pradeep', 'speciality': 'General Dentistry', 'phone': '+91 9550686566', 'clinicName': 'GLS DENTAL', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          // 2 distinct doctors sharing Devis Clinic phone 8985732915
          {'id': 'doc-devis-1', 'user_id': 'u-devis-1', 'name': 'Dr. Nikhil', 'speciality': 'General Medicine', 'phone': '+91 8985732915', 'clinicName': 'Devis Clinic', 'verification_status': 'APPROVED', 'availability_status': 'Available', 'status': 'ACTIVE'},
          {'id': 'doc-devis-2', 'user_id': 'u-devis-2', 'name': 'Dr. Loke', 'speciality': 'General Dentistry', 'phone': '+91 8985732915', 'clinicName': 'Devis Clinic', 'verification_status': 'PENDING_VERIFICATION', 'availability_status': 'Unavailable', 'status': 'ACTIVE'},
        ];

    final svc = PatientProblemService();
    await svc.syncDoctorsFromApi(adminView: true, includeUnavailable: true);

    expect(svc.allDoctors.length, 6);
    expect(svc.allDoctors.map((d) => d.id).toSet().length, 6);
  });

  test('AdminWebMetricsSnapshot parses optional doctor breakdown fields and stays backward-compatible', () {
    final full = AdminWebMetricsSnapshot.fromApiResponse({
      'success': true,
      'scope': 'main_admin',
      'fetchedAt': '2026-12-19T08:00:00Z',
      'metrics': {
        'patients': 60,
        'doctors': 23,
        'approvedDoctors': 22,
        'doctorsPendingVerification': 1,
        'activeDoctors': 23,
        'inactiveDoctors': 0,
        'availableDoctors': 19,
        'busyDoctors': 1,
        'unavailableDoctors': 3,
        'clinics': 9,
        'totalReferrals': 21,
        'totalAppointments': 22,
        'requestsAwaitingDoctor': 1,
      },
    });
    expect(full.doctors, 23);
    expect(full.approvedDoctors, 22);
    expect(full.doctorsPendingVerification, 1);
    expect(full.activeDoctors, 23);
    expect(full.inactiveDoctors, 0);
    expect(full.unavailableDoctors, 3);

    // Older backend payload without breakdown fields must still parse cleanly
    final legacy = AdminWebMetricsSnapshot.fromApiResponse({
      'success': true,
      'scope': 'main_admin',
      'metrics': {
        'patients': 60,
        'doctors': 23,
        'clinics': 9,
        'totalReferrals': 21,
        'totalAppointments': 22,
        'doctorsPendingVerification': 1,
        'requestsAwaitingDoctor': 1,
      },
    });
    expect(legacy.doctors, 23);
    expect(legacy.approvedDoctors, isNull);
    expect(legacy.activeDoctors, isNull);
  });

  testWidgets('AdminDashboardScreen displays all doctors sharing a clinic phone with accurate breakdown and preserves patient/clinic/coordinator counts', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    ApiService.debugAdminAppointmentsOverride = () async => [];
    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async => [];
    ApiService.debugFetchAdminDentistsOverride = () async => [
          for (int i = 1; i <= 5; i++)
            {
              'id': 'doc-shared-$i',
              'user_id': 'u-shared-$i',
              'name': 'Dr. Shared $i',
              'speciality': 'General Dentistry',
              'qualifications': 'BDS',
              'experience_years': 4,
              'clinicName': 'GLS DENTAL',
              'phone': '+91 9550686566',
              'email': 'shared$i@gshealth.test',
              'availability_status': i == 5 ? 'Unavailable' : 'Available',
              'verification_status': i == 5 ? 'PENDING_VERIFICATION' : 'APPROVED',
              'status': 'ACTIVE',
            },
        ];

    final svc = PatientProblemService();
    // 5 doctors sharing the same clinic phone + 1 pending unavailable doctor
    for (int i = 1; i <= 5; i++) {
      svc.addTestDoctor(
        DoctorModel(
          id: 'doc-shared-$i',
          userId: 'u-shared-$i',
          name: 'Dr. Shared $i',
          specialty: 'General Dentistry',
          qualification: 'BDS',
          experienceYears: 4,
          rating: 4.5,
          reviewCount: 2,
          clinicName: 'GLS DENTAL',
          phone: '+91 9550686566',
          email: 'shared$i@gshealth.test',
          status: i == 5 ? 'Unavailable' : 'Available',
          verificationStatus: i == 5 ? 'PENDING_VERIFICATION' : 'APPROVED',
          accountStatus: 'ACTIVE',
          nextAvailableSlots: const [],
          consultationFee: '',
        ),
      );
    }
    svc.addTestPatient(PatientProfile(id: 'pat-1', name: 'Anu', phone: '9063663180', email: 'anu@test.com'));
    svc.addTestClinic(ClinicModel(id: 'cl-1', clinicName: 'GLS DENTAL', location: 'Warangal'));
    svc.addTestSubAdminForTesting({'id': 'sa-1', 'name': 'Coord', 'email': 'coord@test.com', 'status': 'ACTIVE'});

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AdminDashboardScreen()),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.widget<Text>(find.byKey(const Key('admin_stat_value_dentists'))).data, '5');
    expect(tester.widget<Text>(find.byKey(const Key('admin_stat_subtitle_dentists'))).data, '4 Approved • 1 Pending • 1 Off');
    expect(tester.widget<Text>(find.byKey(const Key('admin_stat_value_patients'))).data, '1');
    expect(tester.widget<Text>(find.byKey(const Key('admin_stat_value_clinics'))).data, '1');
    expect(tester.widget<Text>(find.byKey(const Key('admin_stat_value_sub_admins'))).data, '1');
  });

  testWidgets('AdminWebOverviewPanel renders doctor breakdown subtitle cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    AdminQuickActionData noop(String id) => AdminQuickActionData(id: id, label: id, icon: Icons.star_border, onTap: () {});

    await tester.pumpWidget(
      MaterialApp(
        home: AdminWebPortalScope(
          child: Scaffold(
            body: AdminWebOverviewPanel(
              stats: [
                AdminStatCardData(
                  id: 'dentists',
                  label: 'Doctors',
                  value: 23,
                  subtitle: '22 Approved • 1 Pending • 3 Off',
                  icon: Icons.medical_services_outlined,
                  onTap: () {},
                ),
                AdminStatCardData(
                  id: 'patients',
                  label: 'Patients',
                  value: 60,
                  icon: Icons.people_outline_rounded,
                  onTap: () {},
                ),
              ],
              waitingCount: 1,
              clinicsAction: noop('c'),
              referralsAction: noop('r'),
              sponsoredAction: noop('a'),
              smsAction: noop('s'),
              ads: const [],
              appointments: const [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.widget<Text>(find.byKey(const Key('admin_web_stat_value_dentists'))).data, '23');
    expect(tester.widget<Text>(find.byKey(const Key('admin_web_stat_subtitle_dentists'))).data, '22 Approved • 1 Pending • 3 Off');
    expect(tester.widget<Text>(find.byKey(const Key('admin_web_stat_value_patients'))).data, '60');
    expect(tester.takeException(), isNull);
  });
}
