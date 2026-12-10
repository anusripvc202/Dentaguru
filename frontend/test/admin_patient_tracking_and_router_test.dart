import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/routes/app_router.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/features/admin/presentation/screens/patient_details_screen.dart';
import 'package:dentaguru/features/admin/presentation/widgets/admin_patient_directory_panel.dart';

UserSession _makeSession(String role) => UserSession(
      userId: 'user-$role',
      role: role,
      token: 'valid-jwt-token-$role',
      name: 'Test $role',
      email: '$role@gshealth.in',
      phone: '9000000000',
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(hours: 2)),
    );

void main() {
  group('Phase 1.6 — Frontend Route Protection (app_router.dart)', () {
    const newlyProtected = [
      '/dentist/patient-record',
      '/admin/referrals',
      '/dentist/profile',
      '/clinic/profile',
      '/admin/profile',
    ];

    test('Unauthenticated users are redirected to /login for all newly protected routes', () {
      for (final route in newlyProtected) {
        expect(
          evaluateRouteRedirect(path: route, session: null),
          equals('/login'),
          reason: 'Unauthenticated user must be redirected from $route',
        );
      }
    });

    test('Patients cannot access doctor, clinic, or admin routes', () {
      final patientSession = _makeSession('Patient');
      for (final route in newlyProtected) {
        expect(
          evaluateRouteRedirect(path: route, session: patientSession),
          equals('/patient'),
          reason: 'Patient must be redirected from $route',
        );
      }
    });

    test('Doctors can access /dentist/patient-record and /dentist/profile, but not admin/clinic routes', () {
      final docSession = _makeSession('Dentist');
      expect(evaluateRouteRedirect(path: '/dentist/patient-record', session: docSession), isNull);
      expect(evaluateRouteRedirect(path: '/dentist/profile', session: docSession), isNull);
      expect(evaluateRouteRedirect(path: '/admin/referrals', session: docSession), equals('/dentist'));
      expect(evaluateRouteRedirect(path: '/admin/profile', session: docSession), equals('/dentist'));
      expect(evaluateRouteRedirect(path: '/clinic/profile', session: docSession), equals('/dentist'));
    });

    test('Clinics can access /clinic/profile, but not dentist or admin routes', () {
      final clinicSession = _makeSession('Clinic');
      expect(evaluateRouteRedirect(path: '/clinic/profile', session: clinicSession), isNull);
      expect(evaluateRouteRedirect(path: '/dentist/patient-record', session: clinicSession), equals('/clinic'));
      expect(evaluateRouteRedirect(path: '/admin/referrals', session: clinicSession), equals('/clinic'));
    });

    test('Main Admin can access /admin/profile and /admin/referrals; Sub-Admin can access /admin/referrals but not /admin/profile', () {
      final mainAdminSession = _makeSession('Admin');
      final subAdminSession = _makeSession('Sub-Admin');
      expect(evaluateRouteRedirect(path: '/admin/profile', session: mainAdminSession), isNull);
      expect(evaluateRouteRedirect(path: '/admin/referrals', session: mainAdminSession), isNull);
      expect(evaluateRouteRedirect(path: '/admin/referrals', session: subAdminSession), isNull);
      expect(evaluateRouteRedirect(path: '/admin/profile', session: subAdminSession), equals('/sub-admin'));
    });
  });

  group('Phase 2.1 — Admin Patient Directory UI & Filters (Laptop + Mobile)', () {
    final patients = [
      PatientProfile(
        id: '11111111-1111-4111-8111-111111111111',
        name: 'Aarav Sharma',
        phone: '+91 9000011111',
        email: 'aarav@test.in',
        city: 'Hyderabad',
        state: 'Telangana',
        district: 'Hyderabad',
        districtId: 'dist-hyd',
        pincode: '500001',
        createdAt: DateTime(2026, 6, 15),
        trackingStatus: 'In Treatment',
        assignedDoctorId: 'doc-1',
        assignedDoctorName: 'Dr. Kavya Rao',
        latestAppointmentStatus: 'CONFIRMED',
      ),
      PatientProfile(
        id: '22222222-2222-4222-8222-222222222222',
        name: 'Priya Verma',
        phone: '+91 9000022222',
        email: 'priya@test.in',
        city: 'Warangal',
        state: 'Telangana',
        district: 'Warangal',
        districtId: 'dist-wgl',
        pincode: '506001',
        createdAt: DateTime(2026, 7, 20),
        trackingStatus: 'Registered',
        latestAppointmentStatus: null,
      ),
    ];

    final districts = [
      {'id': 'dist-hyd', 'name': 'Hyderabad', 'state': 'Telangana'},
      {'id': 'dist-wgl', 'name': 'Warangal', 'state': 'Telangana'},
    ];

    testWidgets('Displays all tracking columns and filters by ID & Assigned/Unassigned on Laptop viewport', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      PatientProfile? opened;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminPatientDirectoryPanel(
              patients: patients,
              districts: districts,
              doctors: const [],
              problemService: PatientProblemService(),
              onAddPatient: () {},
              onOpenPatient: (p) => opened = p,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('Priya Verma'), findsOneWidget);
      expect(find.text('Dr. Kavya Rao'), findsOneWidget);
      expect(find.text('In Treatment'), findsOneWidget);
      expect(find.text('CONFIRMED'), findsOneWidget);
      expect(find.text('15 Jun 2026'), findsOneWidget);

      // Filter by Unassigned
      await tester.tap(find.byKey(const Key('admin_patients_assignment_unassigned')));
      await tester.pumpAndSettle();
      expect(find.text('Priya Verma'), findsOneWidget);
      expect(find.text('Aarav Sharma'), findsNothing);

      // Reset to All & search by Patient ID
      await tester.tap(find.byKey(const Key('admin_patients_assignment_all')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('admin_patients_search_field')), '11111111');
      await tester.pumpAndSettle();
      expect(find.text('Aarav Sharma'), findsOneWidget);
      expect(find.text('Priya Verma'), findsNothing);

      // Click patient row (or ensure Track button visible) opens patient
      await tester.ensureVisible(find.text('Track'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Track'));
      await tester.pumpAndSettle();
      expect(opened?.id, equals('11111111-1111-4111-8111-111111111111'));
    });

    testWidgets('Renders responsive mobile cards with zero RenderFlex overflow on 390x844 viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminPatientDirectoryPanel(
              patients: patients,
              districts: districts,
              doctors: const [],
              problemService: PatientProblemService(),
              onAddPatient: () {},
              onOpenPatient: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Track Patient'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  });

  group('Phase 2.2 — Complete 7-Tab Admin Patient Details Screen', () {
    tearDown(() {
      ApiService.debugFetchAdminPatientTrackingOverride = null;
    });

    testWidgets('Renders all 7 tabs with real backend data and NO hardcoded Active status', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ApiService.debugFetchAdminPatientTrackingOverride = (patientId) async => {
            'success': true,
            'overview': {
              'id': patientId,
              'name': 'Aarav Sharma',
              'status': 'In Treatment',
              'registrationDate': '2026-06-15T10:00:00.000Z',
              'assignedDoctor': {'id': 'doc-1', 'name': 'Dr. Kavya Rao', 'specialty': 'Cardiology'},
              'latestActivity': {
                'type': 'APPOINTMENT_BOOKED',
                'title': 'Appointment Booked with Dr. Kavya Rao',
                'timestamp': '2026-08-10T09:00:00.000Z',
              },
            },
            'appointments': [
              {
                'id': 'appt-1',
                'date': '2026-08-15',
                'timeSlot': '10:00 AM',
                'doctorName': 'Dr. Kavya Rao',
                'doctorSpecialty': 'Cardiology',
                'clinicName': 'Apex Heart Clinic',
                'consultationType': 'In-Person',
                'treatment': 'Cardiac Checkup',
                'status': 'CONFIRMED',
                'isCompleted': false,
                'isRescheduled': false,
                'isCancelled': false,
              },
            ],
            'referrals': {
              'sent': [
                {
                  'id': 'ref-1',
                  'referrerName': 'Aarav Sharma',
                  'referredPatientName': 'Rahul',
                  'destinationDoctorName': 'Dr. Kavya Rao',
                  'status': 'ACCEPTED',
                  'createdAt': '2026-08-13T10:00:00.000Z',
                },
              ],
              'received': [],
            },
            'records': [
              {
                'id': 'rec-1',
                'title': 'Cardiac E-Prescription',
                'category': 'Prescription',
                'type': 'prescription',
                'doctorName': 'Dr. Kavya Rao',
                'items': [
                  {'name': 'Metoprolol 25mg', 'dosage': '1 tab', 'frequency': 'Daily'},
                ],
                'uploadedAt': '2026-08-14T10:00:00.000Z',
              },
            ],
            'consultations': {
              'problemRequests': [
                {
                  'id': 'req-1',
                  'problemCategory': 'Chest Pain',
                  'problemDescription': 'Mild chest tightness',
                  'adminReviewStatus': 'ADMIN_REVIEWED',
                  'adminNotes': 'Assigned to Cardiology',
                  'assignedDoctorName': 'Dr. Kavya Rao',
                  'createdAt': '2026-08-08T10:00:00.000Z',
                },
              ],
              'consultationRecords': [
                {
                  'id': 'rec-1',
                  'diagnosis': 'Mild Angina',
                  'doctorName': 'Dr. Kavya Rao',
                  'treatment': 'Beta blockers + rest',
                  'followUpDate': '2026-09-01T00:00:00.000Z',
                  'prescriptionsCount': 1,
                  'date': '2026-08-14T10:00:00.000Z',
                },
              ],
            },
            'assignmentHistory': [
              {
                'id': 'asgn-1',
                'previousDoctorName': 'Dr. Initial',
                'doctorName': 'Dr. Kavya Rao',
                'assignedByName': 'Main Admin',
                'assignedByRole': 'MAIN_ADMIN',
                'assignmentSource': 'MAIN_ADMIN_ASSIGNMENT',
                'reason': 'Specialist reassignment',
                'status': 'REASSIGNED',
                'createdAt': '2026-08-09T11:00:00.000Z',
              },
            ],
            'timeline': [
              {
                'type': 'REGISTRATION',
                'title': 'Patient Registered',
                'description': 'Aarav Sharma registered on GS Health.',
                'actor': 'Aarav Sharma',
                'timestamp': '2026-06-15T10:00:00.000Z',
              },
            ],
            'unavailableHistoricalInfo': [
              'Granular appointment status transition history is not stored as a separate audit table in the current schema.',
            ],
          };

      final patient = PatientProfile(
        id: '11111111-1111-4111-8111-111111111111',
        name: 'Aarav Sharma',
        phone: '+91 9000011111',
        email: 'aarav@test.in',
        city: 'Hyderabad',
        state: 'Telangana',
        district: 'Hyderabad',
        districtId: 'dist-hyd',
        createdAt: DateTime(2026, 6, 15),
        trackingStatus: 'In Treatment',
      );

      await tester.pumpWidget(MaterialApp(home: PatientDetailsScreen(patient: patient)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      Future<void> switchTab(String keyName) async {
        await tester.tap(find.byKey(Key(keyName)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // Overview: Real status shown, hardcoded 'Active' NOT shown
      expect(find.byKey(const Key('patient_details_real_status_badge')), findsOneWidget);
      expect(find.text('In Treatment'), findsWidgets);
      expect(find.text('Active'), findsNothing);
      expect(find.textContaining('Appointment Booked with Dr. Kavya Rao'), findsOneWidget);

      // Tab B: Appointments
      await switchTab('patient_tracking_tab_appointments');
      expect(find.text('Cardiac Checkup'), findsOneWidget);
      expect(find.text('Apex Heart Clinic'), findsOneWidget);

      // Tab C: Referrals
      await switchTab('patient_tracking_tab_referrals');
      expect(find.text('Sent Referrals (1)'), findsOneWidget);
      expect(find.text('Received Referrals (0)'), findsOneWidget);

      // Tab D: Records & Rx
      await switchTab('patient_tracking_tab_records');
      expect(find.text('Cardiac E-Prescription'), findsOneWidget);
      expect(find.text('Preview Details'), findsOneWidget);

      // Tab E: Consultations
      await switchTab('patient_tracking_tab_consultations');
      expect(find.text('Chest Pain'), findsOneWidget);
      expect(find.text('Mild Angina'), findsOneWidget);

      // Tab F: Assignments
      await switchTab('patient_tracking_tab_assignments');
      expect(find.text('Dr. Initial → Dr. Kavya Rao'), findsOneWidget);

      // Tab G: Timeline
      await switchTab('patient_tracking_tab_timeline');
      expect(find.text('Patient Registered'), findsOneWidget);
      expect(find.text('Unavailable / Unlogged Historical Information'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
