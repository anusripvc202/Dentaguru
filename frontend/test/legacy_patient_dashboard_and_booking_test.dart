import 'dart:convert';
import 'dart:typed_data';

import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/constants/booking_rules_config.dart';
import 'package:dentaguru/core/models/referral_model.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/utils/doctor_search_helper.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:dentaguru/features/patient/presentation/widgets/book_visit_flow_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Valid 1x1 transparent PNG bytes so Image.memory decodes cleanly in widget tests
  final Uint8List valid1x1Png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  late List<Map<String, dynamic>> mockDoctorsRaw;
  late List<Map<String, dynamic>> mockClinicsRaw;
  late Map<String, String> privateDoctorPhonesById;
  late List<Map<String, dynamic>> createdAppointmentPayloads;
  late List<Map<String, dynamic>> createdAppointmentRows;

  void installMocks({Map<String, dynamic>? remotePatientProfile}) {
    createdAppointmentPayloads = [];
    createdAppointmentRows = [];
    privateDoctorPhonesById = {
      'doc-akhil-1': '9848011223',
      'doc-anuja-2': '9848099887',
      'doc-arun-3': '9440123456',
      'doc-emmanuel-4': '9701234567',
    };

    mockClinicsRaw = [
      {
        'id': 'clinic-gls-1',
        'clinic_name': 'Gls',
        'phone': '6309149047',
        'location': 'Hanamkonda Main Road',
        'city': 'Warangal',
        'district': 'Warangal',
        'state': 'Telangana',
        'pincode': '506164',
        'verified': true,
        'verification_status': 'APPROVED',
        'associatedDoctorsCount': 1,
      },
      {
        'id': 'clinic-gls-branch-2',
        'clinic_name': 'Gls Dental Studio',
        'phone': '9550686566',
        'location': 'Subedari Road',
        'city': 'Warangal',
        'district': 'Warangal',
        'state': 'Telangana',
        'pincode': '506001',
        'verified': true,
        'verification_status': 'APPROVED',
        'associatedDoctorsCount': 1,
      },
      {
        'id': 'clinic-guntur-3',
        'clinic_name': 'Guntur Heart Care',
        'phone': '8897012345',
        'location': 'Brodipet 4th Lane',
        'city': 'Guntur',
        'district': 'Guntur',
        'state': 'Andhra Pradesh',
        'pincode': '522601',
        'verified': true,
        'verification_status': 'APPROVED',
        'associatedDoctorsCount': 1,
      },
    ];

    mockDoctorsRaw = [
      {
        'id': 'doc-akhil-1',
        'user_id': 'u-akhil-1',
        'name': 'Dr. Akhil',
        'specialty': 'Endocrinology',
        'qualification': 'MBBS, MD, DM',
        'experienceYears': 5,
        'clinic_id': '',
        'clinicName': '',
        'pincode': '506001',
        'city': 'Warangal',
        'state': 'Telangana',
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'nextAvailableSlots': ['10:00 AM', '11:30 AM'],
        'consultationFee': '₹600',
      },
      {
        'id': 'doc-anuja-2',
        'user_id': 'u-anuja-2',
        'name': 'Dr. Anuja',
        'specialty': 'General Dentistry',
        'department': 'Conservative Dentistry',
        'qualification': 'BDS, MDS',
        'experienceYears': 1,
        'clinic_id': 'clinic-gls-1',
        'clinicName': 'Gls',
        'clinicPhone': '6309149047',
        'phone': '+91 6309149047',
        'clinicAddress': 'Hanamkonda Main Road',
        'city': 'Warangal',
        'state': 'Telangana',
        'pincode': '',
        'associatedClinics': [
          {
            'clinicId': 'clinic-gls-1',
            'clinicName': 'Gls',
            'phone': '6309149047',
            'city': 'Warangal',
            'pincode': '506164',
            'clinicAddress': 'Hanamkonda Main Road',
          },
          {
            'clinicId': 'clinic-gls-branch-2',
            'clinicName': 'Gls Dental Studio',
            'phone': '9550686566',
            'city': 'Warangal',
            'pincode': '506001',
            'clinicAddress': 'Subedari Road',
          },
        ],
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'nextAvailableSlots': ['10:30 AM', '03:00 PM'],
        'consultationFee': '₹500',
      },
      {
        // Intentionally uses 'Dr. Dr.Arun' / 'Dr.Arun' to verify Legacy name normalization -> 'Dr. Arun'
        'id': 'doc-arun-3',
        'user_id': 'u-arun-3',
        'name': 'Dr. Dr.Arun',
        'users': {'name': 'Dr.Arun', 'pincode': '522601'},
        'specialty': 'Cardiology',
        'qualification': 'MBBS, MD, DM',
        'experienceYears': 5,
        'clinic_id': 'clinic-guntur-3',
        'clinicName': 'Guntur Heart Care',
        'clinicPhone': '8897012345',
        'pincode': '',
        'city': 'Guntur',
        'state': 'Andhra Pradesh',
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'nextAvailableSlots': ['11:00 AM', '04:00 PM'],
        'consultationFee': '₹800',
      },
      {
        'id': 'doc-emmanuel-4',
        'user_id': 'u-emmanuel-4',
        'name': 'Dr. Emmanuel',
        'specialty': 'General Medicine',
        'qualification': 'MBBS, MD',
        'experienceYears': 5,
        'clinic_id': '',
        'clinicName': '',
        'pincode': '500081',
        'city': 'Hyderabad',
        'state': 'Telangana',
        'availability_status': 'Available',
        'verification_status': 'APPROVED',
        'onlineConsultationEnabled': true,
        'inPersonConsultationEnabled': false,
        'nextAvailableSlots': ['05:00 PM'],
        'consultationFee': '₹450',
      },
    ];

    ApiService.debugFetchAppointmentsOverride =
        ({String? patientId, String? dentistId}) async =>
            List<Map<String, dynamic>>.from(createdAppointmentRows);
    ApiService.debugAdminAppointmentsOverride = () async => [];
    ApiService.debugFetchNotificationsOverride =
        ({String? role, String? userId}) async => [];
    ApiService.debugFetchDoctorLanguagesOverride =
        ({bool includeUnavailable = false}) async => ['English', 'Telugu'];
    ApiService.debugFetchClinicsOverride = () async => mockClinicsRaw;
    ApiService.debugFetchDoctorReferralsOverride =
        ({String? doctorId}) async => [];
    ApiService.debugFetchClinicReferralsOverride =
        ({String? clinicId, String? clinicName}) async => [];
    ApiService.debugFetchConversationsOverride = () async => [];
    ApiService.debugFetchMyDoctorsOverride =
        ({required String patientId}) async => <String>[];

    ApiService.debugFetchClinicsFilteredOverride =
        ({String? search, String? city, String? pincode}) async {
      final q = (search ?? pincode ?? '').trim();
      final clinics = mockClinicsRaw
          .map((m) => ClinicModel.fromJson(m))
          .where((c) => q.isEmpty || DoctorSearchHelper.matchesClinicModel(c, q))
          .map((c) => mockClinicsRaw.firstWhere((m) => m['id'] == c.id))
          .toList();
      return {
        'success': true,
        'isAuthoritative': true,
        'clinics': clinics,
      };
    };

    ApiService.debugFetchDentistsOverride = ({
      String? state,
      String? city,
      String? pincode,
      String? specialty,
      String? availability,
      String? language,
      List<String>? languages,
      String? search,
      bool includeUnavailable = false,
    }) async {
      final q = (search ?? '').trim();
      final qDigits = q.replaceAll(RegExp(r'[^0-9]'), '');
      final clinics =
          mockClinicsRaw.map((m) => ClinicModel.fromJson(m)).toList();
      final results = <Map<String, dynamic>>[];
      for (final raw in mockDoctorsRaw) {
        final model = DoctorModel.fromJson(raw);
        if (q.isEmpty) {
          results.add(raw);
          continue;
        }
        final matchesPublic = DoctorSearchHelper.matchesDoctorModel(
          model,
          q,
          knownClinics: clinics,
        );
        final privatePhone = privateDoctorPhonesById[model.id] ?? '';
        final matchesPrivateDoctorMobile =
            qDigits.length >= 3 && privatePhone.contains(qDigits);
        if (matchesPublic || matchesPrivateDoctorMobile) {
          results.add(raw);
        }
      }
      return results;
    };

    ApiService.debugHttpClient = MockClient((req) async {
      final path = req.url.path;
      if (req.method == 'GET' && path.contains('/patient/profile')) {
        if (remotePatientProfile != null) {
          return http.Response(
            jsonEncode({'success': true, 'user': remotePatientProfile}),
            200,
          );
        }
        return http.Response(jsonEncode({'success': false}), 404);
      }
      if (req.method == 'GET' && path.contains('doctor-availability')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'availability': {
              'doctorId': req.url.queryParameters['doctorId'] ?? '',
              'date': req.url.queryParameters['date'] ?? '',
              'consultationType':
                  req.url.queryParameters['consultationType'] ?? 'In-Person',
              'isBlocked': false,
              'availableSlots': ['10:30 AM', '03:00 PM'],
              'bookedSlots': <String>[],
              'blockedSlots': <Map<String, dynamic>>[],
            },
          }),
          200,
        );
      }
      if (req.method == 'POST' && path.contains('slot-lock')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'lock': {
              'lockId': 'lock-test-1',
              'expiresAt': DateTime.now()
                  .add(const Duration(minutes: 5))
                  .toIso8601String(),
            },
          }),
          200,
        );
      }
      if (req.method == 'POST' && path.contains('appointments')) {
        final decoded = req.body.isNotEmpty
            ? Map<String, dynamic>.from(jsonDecode(req.body) as Map)
            : <String, dynamic>{};
        createdAppointmentPayloads.add(decoded);
        final createdRow = <String, dynamic>{
          'id': 'appt-booked-${createdAppointmentPayloads.length}',
          'status': 'PENDING',
          ...decoded,
        };
        createdAppointmentRows.add(createdRow);
        return http.Response(
          jsonEncode({
            'success': true,
            'status': 'PENDING',
            'appointment': createdRow,
          }),
          201,
        );
      }
      return http.Response(jsonEncode({'success': true, 'data': []}), 200);
    });
  }

  void clearMocks() {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugAdminAppointmentsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchDoctorLanguagesOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugFetchClinicsFilteredOverride = null;
    ApiService.debugFetchDoctorReferralsOverride = null;
    ApiService.debugFetchClinicReferralsOverride = null;
    ApiService.debugFetchConversationsOverride = null;
    ApiService.debugFetchMyDoctorsOverride = null;
  }

  Future<void> pumpFrames(WidgetTester tester,
      {int count = 6, int ms = 120}) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(Duration(milliseconds: ms));
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    BookingRulesConfig.resetDefaults();
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    installMocks();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    BookingRulesConfig.resetDefaults();
    clearMocks();
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  group('Part 1 & 2: Doctor Name Normalization, Storage Photo Normalization & Patient Profile Persistence', () {
    test('DoctorModel normalizes Dr.Arun / Dr. Dr.Arun to Dr. Arun and enriches pincode from users/associatedClinics', () {
      final arun = DoctorModel.fromJson({
        'id': '083c4c48-82d2-4b34-87aa-99341e0b1fa4',
        'name': 'Dr. Dr.Arun',
        'users': {'name': 'Dr.Arun', 'pincode': '522601'},
        'specialty': 'Cardiology',
        'pincode': '',
      });
      expect(arun.name, 'Dr. Arun');
      expect(arun.displayFullName, 'Dr. Arun');
      expect(arun.pincode, '522601');

      final anuja = DoctorModel.fromJson({
        'id': 'doc-anuja',
        'name': 'Dr. Anuja',
        'specialty': 'General Dentistry',
        'pincode': '',
        'associatedClinics': [
          {
            'clinicId': 'clinic-gls-1',
            'clinicName': 'Gls',
            'phone': '6309149047',
            'pincode': '506164',
            'city': 'Warangal',
          },
        ],
      });
      expect(anuja.pincode, '506164');
      expect(anuja.clinicName, 'Gls');

      // Ensure names starting with 'Dr' (like Dravid) do not lose letters
      expect(DoctorModel.formatDoctorDisplayName('Dravid Kumar'), 'Dr. Dravid Kumar');
      expect(DoctorModel.formatDoctorDisplayName('Dr.Arun'), 'Dr. Arun');
      expect(DoctorModel.formatDoctorDisplayName('Dr. Dr.Arun'), 'Dr. Arun');

      // Referral doctor name normalization
      final ref = PatientReferral.fromJson({
        'id': 'ref-1',
        'referredPatientName': 'Nani',
        'doctorName': 'Dr. Dr.Arun',
      });
      expect(ref.doctorName, 'Dr. Arun');
    });

    test('PatientProfile.parseProfilePhoto rewrites legacy ojinzcdldwugpnxrnjcq storage URLs and resolves relative bucket paths', () {
      final activeBase = ApiConstants.supabaseUrl.replaceAll(RegExp(r'/+$'), '');
      final rewritten = PatientProfile.parseProfilePhoto(
        'https://ojinzcdldwugpnxrnjcq.supabase.co/storage/v1/object/public/dentaguru-storage/patients/anu_flower.jpg',
      );
      expect(
        rewritten.url,
        '$activeBase/storage/v1/object/public/dentaguru-storage/patients/anu_flower.jpg',
      );

      final relative = PatientProfile.parseProfilePhoto('patients/anu_avatar.png');
      expect(
        relative.url,
        '$activeBase/storage/v1/object/public/dentaguru-storage/patients/anu_avatar.png',
      );
    });

    test('Existing patient name (Anu) and profile image survive ensureAuthenticatedSession and syncCurrentPatientProfileFromApi without reverting to generic Patient or wiping photo', () async {
      final base64Photo = 'data:image/png;base64,${base64Encode(valid1x1Png)}';

      // Remote /patient/profile returns generic 'Patient' stub without profilePhoto (migrated QA stub case)
      installMocks(
        remotePatientProfile: {
          'id': 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
          'name': 'Patient',
          'phone': '9063663180',
          'email': 'user_9063663180@dentaguru.internal',
          'profilePhoto': null,
        },
      );

      await SessionService().saveSession(
        token: 'jwt-anu-test',
        role: 'Patient',
        userId: 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
        name: 'Anu',
        phone: '9063663180',
        email: 'user_9063663180@dentaguru.internal',
        metadata: {'profilePhoto': base64Photo},
      );

      final svc = PatientProblemService();
      svc.updatePatientProfile(
        id: 'bed5a377-50d2-4a05-9183-57df39f2eb8c',
        name: 'Anu',
        email: 'user_9063663180@dentaguru.internal',
        phone: '9063663180',
        age: '27',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9063663180',
        photoBytes: valid1x1Png,
        syncRemote: false,
      );

      // Dashboard startup calls ensureAuthenticatedSession() + syncCurrentPatientProfileFromApi()
      final restoredSession = await SessionService().ensureAuthenticatedSession();
      expect(restoredSession, isNotNull);
      await svc.syncCurrentPatientProfileFromApi();

      expect(svc.currentPatient.name, 'Anu');
      expect(svc.currentPatient.photoBytes, isNotNull);
      expect(svc.currentPatient.photoBytes!.isNotEmpty, isTrue);
    });
  });

  group('Part 1–6: Legacy Patient Dashboard UI, All 6 Book Consultation Search Criteria & Complete Booking Flow', () {
    testWidgets(
      'Patient Dashboard displays Anu, profile image, Refer a Friend, Referrals (2) with Delete, Health Records, and Book Consultation FAB without overflow on 360x800',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const patientUid = 'bed5a377-50d2-4a05-9183-57df39f2eb8c';
        await SessionService().saveSession(
          token: 'jwt-anu-dashboard',
          role: 'Patient',
          userId: patientUid,
          name: 'Anu',
          phone: '9063663180',
          email: 'anu@example.com',
        );

        final svc = PatientProblemService();
        svc.updatePatientProfile(
          id: patientUid,
          name: 'Anu',
          email: 'anu@example.com',
          phone: '9063663180',
          age: '27',
          gender: 'Female',
          bloodGroup: 'O+',
          emergencyContact: '9063663180',
          city: 'Warangal',
          pincode: '506001',
          address: 'Hanamkonda',
          languages: const ['English'],
          photoBytes: valid1x1Png,
          syncRemote: false,
        );
        for (final raw in mockClinicsRaw) {
          svc.addTestClinic(ClinicModel.fromJson(raw));
        }
        for (final raw in mockDoctorsRaw) {
          svc.addTestDoctor(DoctorModel.fromJson(raw));
        }

        // Seed sent & received referrals matching Legacy Screenshot 2
        void seedReferrals() {
        svc.addTestPatientReferral(
          PatientReferral.fromJson({
            'id': 'ref-sent-1',
            'referrerPatientId': patientUid,
            'referrerPatientName': 'Anu',
            'referredPatientName': 'Nani',
            'referredPatientMobile': '8985723568',
            'doctorId': 'doc-sri-1',
            'doctorName': 'Dr. sri',
            'doctorSpecialty': 'Dentistry',
            'requiredSpecialist': 'Dentistry',
            'status': 'Pending',
            'createdAt': '2026-12-14T09:00:00Z',
          }),
          asReceived: false,
        );
        svc.addTestPatientReferral(
          PatientReferral.fromJson({
            'id': 'ref-recv-2',
            'referrerPatientId': 'other-patient-satish',
            'referrerPatientName': 'Satish',
            'referredPatientId': patientUid,
            'referredPatientName': 'Anu',
            'referredPatientMobile': '9063663180',
            'doctorId': 'doc-sri-2',
            'doctorName': 'Dr. sri',
            'doctorSpecialty': 'Neurology',
            'requiredSpecialist': 'Neurology',
            'status': 'Pending',
            'createdAt': '2026-12-15T10:00:00Z',
          }),
          asReceived: true,
        );
        }

        seedReferrals();
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: PatientDashboardScreen(),
            ),
          ),
        );
        await pumpFrames(tester, count: 6);
        // Startup background sync (unreachable network in tests) may replace seeded lists; re-seed after it settles
        if (svc.myCreatedPatientReferrals.isEmpty ||
            svc.receivedForMePatientReferrals.isEmpty) {
          seedReferrals();
        }
        await pumpFrames(tester, count: 3);

        // Header: Patient real name 'Anu', notification bell, profile image avatar
        expect(find.text('Anu'), findsWidgets);
        expect(
          find.byKey(const Key('patient_notifications_bell_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('dashboard_profile_avatar_button')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('dashboard_profile_avatar_button')),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );

        // Refer a Friend sober green banner + My Referrals
        expect(find.text('Refer a Friend'), findsOneWidget);
        expect(find.text('My Referrals'), findsOneWidget);

        // Referrals summary card with count, View All, Nani -> Dr. sri, Referred to Dr. sri, Pending, Delete
        expect(
          find.byKey(const Key('patient_dashboard_referrals_section')),
          findsOneWidget,
        );
        expect(find.text('Referrals (2)'), findsOneWidget);
        expect(find.text('Nani -> Dr. sri'), findsOneWidget);
        expect(find.text('Referred to Dr. sri'), findsOneWidget);
        expect(find.text('Pending'), findsNWidgets(2));
        expect(find.text('Delete'), findsNWidgets(2));

        // Health Records + Book Consultation FAB + Bottom Nav items
        expect(find.text('Health Records'), findsOneWidget);
        expect(find.text('Book Consultation'), findsOneWidget);
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('Find'), findsOneWidget);
        expect(find.text('Visits'), findsOneWidget);
        expect(find.text('Locker'), findsOneWidget);

        // Tap Book Consultation FAB -> opens Legacy Book Consultation (1/4) modal
        await tester.tap(find.text('Book Consultation'));
        await pumpFrames(tester, count: 5);

        expect(find.text('Book Consultation (1/4)'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsOneWidget);
        expect(find.text('Dr. Dr.Arun'), findsNothing);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Gls (+1 more)'), findsOneWidget);
      },
    );

    testWidgets(
      'Migrated patient with generic users.name=Patient resolves own UUID-matched historical name and never leaks another user name',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        const activeUid = 'bed5a377-50d2-4a05-9183-57df39f2eb8c';
        await SessionService().saveSession(
          token: 'jwt-migrated-stub',
          role: 'Patient',
          userId: activeUid,
          name: 'Patient',
          phone: '9063663180',
          email: 'user_9063663180@dentaguru.internal',
        );

        final svc = PatientProblemService();
        svc.updatePatientProfile(
          id: activeUid,
          name: 'Patient',
          email: 'user_9063663180@dentaguru.internal',
          phone: '9063663180',
          age: '',
          gender: '',
          bloodGroup: '',
          emergencyContact: '9063663180',
          syncRemote: false,
        );

        // Seed an unrelated patient's request FIRST and active patient's own request SECOND
        void seedRequests() {
        svc.addTestRequest(
          PatientConsultationRequest(
            id: 'req-unrelated',
            patientId: '99999999-0000-4000-8000-unrelated0001',
            patientName: 'Other Person',
            patientPhone: '9111111111',
            problemCategory: 'General Checkup',
            problemDescription: 'Checkup',
            symptoms: '',
            preferredLocation: 'Hyderabad',
            attachments: const [],
            severity: 'Mild',
            submittedAt: DateTime(2026, 12, 10),
            status: 'COMPLETED',
            state: 'Telangana',
          ),
        );
        svc.addTestRequest(
          PatientConsultationRequest(
            id: 'req-own-anu',
            patientId: activeUid,
            patientName: 'Anu',
            patientPhone: '9063663180',
            problemCategory: 'Dental Checkup',
            problemDescription: 'Checkup',
            symptoms: '',
            preferredLocation: 'Warangal',
            attachments: const [],
            severity: 'Mild',
            submittedAt: DateTime(2026, 12, 12),
            status: 'COMPLETED',
            state: 'Telangana',
          ),
        );
        }

        seedRequests();
        await tester.pumpWidget(
          const ProviderScope(
            child: MaterialApp(
              home: PatientDashboardScreen(),
            ),
          ),
        );
        await pumpFrames(tester, count: 5);
        // Startup background sync may replace seeded requests; re-seed after it settles
        if (!svc.requests.any((r) => r.id == 'req-own-anu')) seedRequests();
        await pumpFrames(tester, count: 3);

        // Resolves 'Anu' from own UUID-matched record, never 'Other Person', and shows clean 'A' initials fallback
        expect(find.text('Anu'), findsWidgets);
        expect(find.text('Other Person'), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('dashboard_profile_avatar_button')),
            matching: find.text('A'),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'BookVisitFlowDialog supports all 6 search criteria, specialty filters, clear button, multi-clinic selection, and full booking to confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        BookingRulesConfig.debugNowOverride = DateTime(2026, 12, 19, 9, 0);

        const patientUid = 'pat-booking-e2e-1';
        await SessionService().saveSession(
          token: 'jwt-booking-e2e',
          role: 'Patient',
          userId: patientUid,
          name: 'Anu',
          phone: '9063663180',
          email: 'anu@example.com',
        );

        final svc = PatientProblemService();
        svc.updatePatientProfile(
          id: patientUid,
          name: 'Anu',
          email: 'anu@example.com',
          phone: '9063663180',
          age: '27',
          gender: 'Female',
          bloodGroup: 'O+',
          emergencyContact: '9063663180',
          city: 'Warangal',
          pincode: '506001',
          address: 'Hanamkonda',
          languages: const ['English'],
          photoBytes: valid1x1Png,
          syncRemote: false,
        );
        for (final raw in mockClinicsRaw) {
          svc.addTestClinic(ClinicModel.fromJson(raw));
        }
        for (final raw in mockDoctorsRaw) {
          svc.addTestDoctor(DoctorModel.fromJson(raw));
        }

        bool bookingSuccessCallbackFired = false;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              home: Scaffold(
                body: BookVisitFlowDialog(
                  enableAutoRefresh: false,
                  onBookingSuccess: () {
                    bookingSuccessCallbackFired = true;
                  },
                ),
              ),
            ),
          ),
        );
        await pumpFrames(tester, count: 5);

        // Initial list shows all 4 eligible doctors (including online-only Dr. Emmanuel) without duplicates
        expect(find.text('Dr. Akhil'), findsOneWidget);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsOneWidget);
        expect(find.text('Dr. Emmanuel'), findsOneWidget);
        // Consultation fee and available consultation mode badges render on doctor cards
        expect(find.text('₹600'), findsWidgets);
        expect(find.text('Online'), findsWidgets);
        expect(find.text('In-Person'), findsWidgets);

        final searchField =
            find.byKey(const Key('book_consultation_doctor_search_field'));

        // Criterion 1: Doctor name (partial)
        await tester.enterText(searchField, 'Arun');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Arun'), findsOneWidget);
        expect(find.text('Dr. Akhil'), findsNothing);

        // Criterion 2: Medical speciality
        await tester.enterText(searchField, 'Endocrinology');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Akhil'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsNothing);

        // Criterion 3: Clinic name
        await tester.enterText(searchField, 'Gls');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Akhil'), findsNothing);

        // Criterion 4: Clinic mobile number (partial & full)
        await tester.enterText(searchField, '6309149047');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsNothing);

        // Criterion 5: Doctor mobile number (privacy-protected backend match)
        await tester.enterText(searchField, '9848011223');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Akhil'), findsOneWidget);
        expect(find.text('Dr. Anuja'), findsNothing);

        // Criterion 6: Pincode (associated clinic pincode 506164 -> Dr. Anuja; doctor pincode 522601 -> Dr. Arun)
        await tester.enterText(searchField, '506164');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsNothing);

        await tester.enterText(searchField, '522601');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Arun'), findsOneWidget);
        expect(find.text('Dr. Anuja'), findsNothing);

        // Combined search + specialty filter chip ('506001' matches Dr. Akhil & Dr. Anuja; chip narrows to General Dentistry)
        await tester.enterText(searchField, '506001');
        await pumpFrames(tester, count: 4);
        expect(find.text('Dr. Akhil'), findsOneWidget);
        expect(find.text('Dr. Anuja'), findsOneWidget);

        final dentistryChip = find.widgetWithText(ChoiceChip, 'Dentistry');
        await tester.ensureVisible(dentistryChip);
        await tester.tap(dentistryChip);
        await pumpFrames(tester, count: 2);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Akhil'), findsNothing);

        // Tap 'All' specialty chip (scroll horizontal ListView all the way back left to x=0 so chip is fully hit-testable)
        final allChip = find.widgetWithText(ChoiceChip, 'All');
        final chipScrollable = find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first;
        tester.state<ScrollableState>(chipScrollable).position.jumpTo(0);
        await pumpFrames(tester, count: 2);
        await tester.tap(allChip);
        await pumpFrames(tester, count: 2);
        await tester.tap(
          find.byKey(const Key('book_consultation_clear_search_btn')),
        );
        await pumpFrames(tester, count: 3);
        expect(find.text('Dr. Akhil'), findsOneWidget);
        expect(find.text('Dr. Anuja'), findsOneWidget);
        expect(find.text('Dr. Arun'), findsOneWidget);
        expect(find.text('Dr. Emmanuel'), findsOneWidget);

        // Step 1 -> Select multi-clinic doctor Dr. Anuja & proceed to Step 2
        await tester.tap(find.text('Dr. Anuja'));
        await pumpFrames(tester, count: 2);
        await tester.tap(find.text('Next: Select Date & Time'));
        await pumpFrames(tester, count: 5);

        expect(find.text('Book Consultation (2/4)'), findsOneWidget);
        expect(find.text('Select Clinic'), findsOneWidget);
        expect(
          find.byKey(const Key('booking_select_clinic_clinic-gls-branch-2')),
          findsOneWidget,
        );

        // Choose second clinic ('Gls Dental Studio') & time slot '10:30 AM'
        await tester.tap(
          find.byKey(const Key('booking_select_clinic_clinic-gls-branch-2')),
        );
        await pumpFrames(tester, count: 2);

        await tester.ensureVisible(find.text('10:30 AM'));
        await tester.tap(find.text('10:30 AM'));
        await pumpFrames(tester, count: 2);

        // Proceed to Step 3: Reason for Visit
        await tester.ensureVisible(find.text('Next: Reason for Visit'));
        await tester.tap(find.text('Next: Reason for Visit'));
        await pumpFrames(tester, count: 4);
        expect(find.text('Book Consultation (3/4)'), findsOneWidget);

        // Proceed to Step 4: Review & Confirm
        await tester.ensureVisible(find.text('Next: Review Booking Details'));
        await tester.tap(find.text('Next: Review Booking Details'));
        await pumpFrames(tester, count: 3);
        expect(find.text('Book Consultation (4/4)'), findsOneWidget);
        expect(find.text('Gls Dental Studio'), findsWidgets);
        expect(find.text('Anu'), findsOneWidget);

        // Confirm & Book Appointment -> creates appointment with chosen clinicId and transitions to Step 5 confirmation
        await tester.ensureVisible(find.text('Confirm & Book Appointment'));
        await tester.tap(find.text('Confirm & Book Appointment'));
        await pumpFrames(tester, count: 5);

        expect(createdAppointmentPayloads.length, 1);
        expect(
          createdAppointmentPayloads.first['clinicId'],
          'clinic-gls-branch-2',
        );
        expect(createdAppointmentPayloads.first['dentistId'], 'doc-anuja-2');
        expect(svc.requests.any((r) => r.id == 'appt-booked-1'), isTrue);

        // Tap 'View in My Appointments' -> fires onBookingSuccess (which switches PatientDashboard to Visits tab)
        await tester.tap(find.text('View in My Appointments'));
        await pumpFrames(tester, count: 3);
        expect(bookingSuccessCallbackFired, isTrue);
      },
    );
  });
}
