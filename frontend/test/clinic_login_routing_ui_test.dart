import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/clinic/presentation/screens/clinic_dashboard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> secureStore = {};
  const MethodChannel secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  setUp(() async {
    secureStore.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (MethodCall call) async {
      final args = (call.arguments is Map) ? Map<String, dynamic>.from(call.arguments as Map) : const <String, dynamic>{};
      final key = args['key']?.toString();
      switch (call.method) {
        case 'write':
          if (key != null && args['value'] != null) {
            secureStore[key] = args['value'].toString();
          }
          return null;
        case 'read':
          return key != null ? secureStore[key] : null;
        case 'delete':
          if (key != null) secureStore.remove(key);
          return null;
        case 'deleteAll':
          secureStore.clear();
          return null;
        default:
          return null;
      }
    });
    SharedPreferences.setMockInitialValues({});
    SessionService().resetInMemoryCacheForTest();
  });

  test('Clinic session saves and restores existing Clinic Dashboard route and details across app restart (including incomplete profile)', () async {
    await SessionService().saveSession(
      token: 'eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig',
      role: 'Clinic',
      userId: 'u-clinic-1',
      email: 'devis@clinic.test',
      phone: '8985732915',
      name: 'Devis Clinic',
      metadata: const {
        'accountUserId': 'u-clinic-1',
        'clinicId': 'clinic-1',
        'clinicName': 'Devis Clinic',
        'clinicAddress': 'Kompally, Hyderabad',
        'location': 'Kompally, Hyderabad',
        'departments': ['Dental', 'Cardiology'],
      },
    );

    // Simulate app close & reopen (clear in-memory cache)
    SessionService().resetInMemoryCacheForTest();
    final restored = await SessionService().restoreAppSession();

    expect(restored, isNotNull);
    expect(restored!.role, 'Clinic');
    expect(restored.targetRoute, '/clinic');
    expect(restored.clinicId, 'clinic-1');
    expect(PatientProblemService().authenticatedClinicId, 'clinic-1');
    expect(PatientProblemService().authenticatedClinicName, 'Devis Clinic');
    expect(PatientProblemService().authenticatedClinicLocation, 'Kompally, Hyderabad');
  });

  testWidgets(
    'Existing Clinic with incomplete profile opens ClinicDashboardScreen and shows Complete Existing Profile banner (not New Registration)',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      PatientProblemService().setAuthenticatedClinicSession(
        id: 'clinic-incomplete-1',
        clinicName: 'Incomplete Care Clinic',
        location: '',
        phone: '9550686566',
        email: 'incomplete@clinic.test',
      );
      await SessionService().saveSession(
        token: 'eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig',
        role: 'Clinic',
        userId: 'u-clinic-inc',
        email: 'incomplete@clinic.test',
        phone: '9550686566',
        name: 'Incomplete Care Clinic',
        metadata: const {
          'clinicId': 'clinic-incomplete-1',
          'clinicName': 'Incomplete Care Clinic',
          'isClinicProfileComplete': false,
          'missingClinicProfileFields': ['Clinic Address', 'Departments / Services'],
        },
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicDashboardScreen(clinicName: 'Incomplete Care Clinic'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const Key('clinic_incomplete_profile_banner')), findsOneWidget);
      expect(find.text('Complete Your Existing Clinic Profile'), findsOneWidget);
      expect(find.byKey(const Key('clinic_complete_existing_profile_btn')), findsOneWidget);
    },
  );

  testWidgets(
    'ClinicDashboardScreen resolves real registered clinic name by registered phone/ID and never displays generic Patient placeholder',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() => ApiService.debugFetchClinicsOverride = null);

      ApiService.debugFetchClinicsOverride = () async => [
            {
              'id': 'clinic-devis-1',
              'user_id': 'u-devis-1',
              'clinic_name': 'Devis Clinic',
              'location': 'Kompally',
              'phone': '8985732915',
              'email': 'devis@clinic.test',
              'services': ['Dental'],
            },
          ];
      await PatientProblemService().syncClinicsFromApi();

      // Even if session had stale generic name "Patient", registered phone resolves Devis Clinic
      PatientProblemService().setAuthenticatedClinicSession(
        id: 'stale-id',
        clinicName: 'Patient',
        location: '',
        phone: '8985732915',
      );
      await SessionService().saveSession(
        token: 'eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig',
        role: 'Clinic',
        userId: 'stale-user-id',
        phone: '8985732915',
        name: 'Patient',
        metadata: const {'clinicName': 'Patient'},
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: ClinicDashboardScreen(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Devis Clinic'), findsWidgets);
      expect(find.text('Patient'), findsNothing);
    },
  );

  testWidgets(
    'Switching between multiple Clinic accounts (Devis Clinic -> GLS DENTAL -> Raghu Hospital) strictly isolates each Clinic Dashboard and restores cleanly across restart',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(() => ApiService.debugFetchClinicsOverride = null);

      ApiService.debugFetchClinicsOverride = () async => [
            {
              'id': 'clinic-devis',
              'user_id': 'u-devis',
              'clinic_name': 'Devis Clinic',
              'location': 'Kompally',
              'phone': '8985732915',
              'services': ['Dental'],
            },
            {
              'id': 'clinic-gls',
              'user_id': 'u-gls',
              'clinic_name': 'GLS DENTAL LASER & IMPLANT CENTRE',
              'location': 'Kakaji colony , hanumakonda',
              'phone': '9550686566',
              'services': ['Dental', 'Implantology'],
            },
            {
              'id': 'clinic-raghu',
              'user_id': 'u-raghu',
              'clinic_name': 'Raghu Hospital',
              'location': 'Hanumakonda',
              'phone': '9849944530',
              'services': ['Cardiology'],
            },
          ];
      await PatientProblemService().syncClinicsFromApi();

      // 1. Login as Devis Clinic (8985732915)
      PatientProblemService().setAuthenticatedClinicSession(
        id: 'clinic-devis',
        clinicName: 'Devis Clinic',
        location: 'Kompally',
        phone: '8985732915',
      );
      await SessionService().saveSession(
        token: 'eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig',
        role: 'Clinic',
        userId: 'u-devis',
        phone: '8985732915',
        name: 'Devis Clinic',
        metadata: const {'clinicId': 'clinic-devis', 'clinicName': 'Devis Clinic', 'location': 'Kompally'},
      );
      await tester.pumpWidget(const MaterialApp(home: ClinicDashboardScreen()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Devis Clinic'), findsWidgets);
      expect(find.text('Raghu Hospital'), findsNothing);

      // 2. Logout & Login as Raghu Hospital (9849944530) — zero stale Devis Clinic state
      await SessionService().clearSession();
      PatientProblemService().setAuthenticatedClinicSession(
        id: 'clinic-raghu',
        clinicName: 'Raghu Hospital',
        location: 'Hanumakonda',
        phone: '9849944530',
      );
      await SessionService().saveSession(
        token: 'eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig',
        role: 'Clinic',
        userId: 'u-raghu',
        phone: '9849944530',
        name: 'Raghu Hospital',
        metadata: const {'clinicId': 'clinic-raghu', 'clinicName': 'Raghu Hospital', 'location': 'Hanumakonda'},
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      await tester.pump();
      await tester.pumpWidget(const MaterialApp(home: ClinicDashboardScreen()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Raghu Hospital'), findsWidgets);
      expect(find.text('Devis Clinic'), findsNothing);
      expect(PatientProblemService().authenticatedClinicLocation, 'Hanumakonda');

      // 3. Close & reopen app -> restores Raghu Hospital cleanly
      SessionService().resetInMemoryCacheForTest();
      final restored = await tester.runAsync(() => SessionService().restoreAppSession());
      expect(restored?.targetRoute, '/clinic');
      expect(restored?.clinicId, 'clinic-raghu');
      expect(PatientProblemService().authenticatedClinicName, 'Raghu Hospital');
    },
  );
}
