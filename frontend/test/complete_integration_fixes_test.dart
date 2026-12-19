import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/admin/presentation/widgets/gs_health_district_management_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchDentistsOverride = null;
    await SessionService().clearSession();
  });

  test('updateClinicDepartmentsApi sends PATCH (not PUT) and returns true on 200', () async {
    String? seenMethod;
    String? seenPath;
    final client = MockClient((req) async {
      seenMethod = req.method;
      seenPath = req.url.path;
      return http.Response(jsonEncode({'success': true}), 200);
    });

    final ok = await http.runWithClient(
      () => ApiService().updateClinicDepartmentsApi('clin-123', ['Endodontics', 'Orthodontics']),
      () => client,
    );
    expect(ok, isTrue);
    expect(seenMethod, 'PATCH');
    expect(seenPath, contains('/clinics/clin-123/departments'));
  });

  test('fetchAdminDentists paginates beyond 50 doctors using fetchRemainingPaginatedPages', () async {
    final seenPages = <String>[];
    final client = MockClient((req) async {
      final page = req.url.queryParameters['page'] ?? '1';
      seenPages.add(page);
      if (page == '1') {
        final items = List.generate(50, (i) => {'id': 'doc-$i', 'name': 'Dr. Page1-$i'});
        return http.Response(
          jsonEncode({
            'success': true,
            'dentists': items,
            'pagination': {'page': 1, 'limit': 50, 'total': 62, 'totalPages': 2, 'hasMore': true},
          }),
          200,
        );
      }
      final items = List.generate(12, (i) => {'id': 'doc-${50 + i}', 'name': 'Dr. Page2-$i'});
      return http.Response(
        jsonEncode({
          'success': true,
          'dentists': items,
          'pagination': {'page': 2, 'limit': 50, 'total': 62, 'totalPages': 2, 'hasMore': false},
        }),
        200,
      );
    });

    final allDocs = await http.runWithClient(() => ApiService().fetchAdminDentists(), () => client);
    expect(seenPages, ['1', '2']);
    expect(allDocs.length, 62);
    expect(ApiService().lastFetchDentistsTotal, 62);
    expect(ApiService().lastFetchDentistsHasMore, isFalse);
  });

  test('fetchSubAdminAssignmentHistory parses assignments key on HTTP 200', () async {
    final client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'subAdminId': 'coord-1',
          'count': 1,
          'assignments': [
            {
              'id': 'asg-1',
              'patient_name': 'Ravi Patient',
              'dentist_name': 'Dr. Ananya',
              'clinic_name': 'Khammam Dental Care',
            }
          ],
        }),
        200,
      );
    });

    final list = await http.runWithClient(
      () => ApiService().fetchSubAdminAssignmentHistory('coord-1'),
      () => client,
    );
    expect(list.length, 1);
    expect(list.first['patient_name'], 'Ravi Patient');
  });

  test('syncDoctorsFromApi preserves department, district, districtId, associatedClinics, accountStatus, and safe rating', () async {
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
    }) async =>
        [
          {
            'id': 'doc-assoc-1',
            'user_id': 'u-doc-1',
            'clinic_id': 'clin-primary',
            'name': 'Dr. Meera Nair',
            'speciality': 'Orthodontics',
            'department': 'Dental Surgery',
            'district': 'Khammam',
            'districtId': 'dist-khm',
            'city': 'Khammam',
            'pincode': '507001',
            'rating': '4.8',
            'reviews_count': 12,
            'accountStatus': 'ACTIVE',
            'verificationStatus': 'APPROVED',
            'associatedClinics': [
              {'clinicId': 'clin-primary', 'clinicName': 'Primary Clinic', 'phone': '9000000001'},
              {'clinicId': 'clin-secondary', 'clinicName': 'Secondary Clinic', 'phone': '9000000002'},
            ],
          }
        ];

    final svc = PatientProblemService();
    await svc.syncDoctorsFromApi();
    expect(svc.allDoctors.length, 1);
    final doc = svc.allDoctors.first;
    expect(doc.department, 'Dental Surgery');
    expect(doc.district, 'Khammam');
    expect(doc.districtId, 'dist-khm');
    expect(doc.accountStatus, 'ACTIVE');
    expect(doc.rating, closeTo(4.8, 0.01));
    expect(doc.reviewCount, 12);
    expect(doc.associatedClinics.length, 2);

    final secClinicDocs = svc.getDoctorsForClinic(
      ClinicModel(id: 'clin-secondary', clinicName: 'Secondary Clinic', location: 'Secondary Location'),
    );
    expect(secClinicDocs.length, 1);
    expect(secClinicDocs.first.id, 'doc-assoc-1');

    final specialist = svc.parseSpecialistMap({
      'id': 'doc-spec-1',
      'name': 'Dr. Specialist',
      'profilePhoto': 'https://wskeaqayzyyuvuupeiis.supabase.co/storage/v1/object/public/dentaguru-storage/avatars/doc.png',
      'district': 'Warangal',
      'associatedClinics': [
        {'clinicId': 'c1', 'clinicName': 'Warangal Clinic'}
      ],
    });
    expect(specialist.profileImageUrl, contains('/avatars/doc.png'));
    expect(specialist.district, 'Warangal');
    expect(specialist.associatedClinics.length, 1);
  });

  testWidgets('GsHealthDistrictManagementPanel displays sub-admin, doctor & patient counts cleanly', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'districts': [
            {
              'id': 'dist-khm',
              'name': 'Khammam',
              'state': 'Telangana',
              'is_active': true,
              'sub_admins_count': 1,
              'assigned_doctors_count': 7,
              'assigned_patients_count': 14,
            }
          ],
        }),
        200,
      );
    });

    await SessionService().saveSession(
      token: 'admin-jwt-for-test',
      role: 'ADMIN',
      userId: 'admin-1',
      email: 'admin@gs.in',
      phone: '9000000000',
      name: 'Main Admin',
    );
    final svc = PatientProblemService();
    await http.runWithClient(() async {
      await svc.syncDistrictsFromApi();
    }, () => client);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: GsHealthDistrictManagementPanel(
              problemService: svc,
              onRefresh: () {},
            ),
          ),
        ),
      ),
    );
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    expect(find.text('Khammam'), findsOneWidget);
    expect(find.text('1 Coordinators'), findsOneWidget);
    expect(find.text('7 Doctors'), findsOneWidget);
    expect(find.text('14 Patients'), findsOneWidget);
  });
}
