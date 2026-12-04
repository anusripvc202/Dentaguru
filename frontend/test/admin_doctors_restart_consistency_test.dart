import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';

String _makeJwt({required int expEpochSeconds, String role = 'ADMIN'}) {
  String b64(Map<String, dynamic> m) =>
      base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  return '${b64({'alg': 'HS256', 'typ': 'JWT'})}.${b64({'id': 'admin-1', 'role': role, 'exp': expEpochSeconds})}.sig';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> secureStore = {};
  const MethodChannel secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

  final List<Map<String, dynamic>> fullAdminDoctors = [
    {
      'id': 'doc-approved',
      'user_id': 'u-1',
      'name': 'Dr. Ananya Approved',
      'role': 'DOCTOR',
      'speciality': 'Cardiology',
      'email': 'ananya@test.local',
      'phone': '9811110001',
      'availability_status': 'Available',
      'verificationStatus': 'APPROVED',
      'certificateStatus': 'APPROVED',
    },
    {
      'id': 'den-pending',
      'user_id': 'u-2',
      'name': 'Dr. Bharat Pending',
      'role': 'Dentist',
      'speciality': 'Orthodontics',
      'email': 'bharat@test.local',
      'phone': '9811110002',
      'availability_status': 'Available',
      'verificationStatus': 'PENDING_VERIFICATION',
      'certificateStatus': 'PENDING_VERIFICATION',
    },
    {
      'id': 'doc-rejected',
      'user_id': 'u-3',
      'name': 'Dr. Chitra Rejected',
      'role': 'DOCTOR',
      'speciality': 'Dermatology',
      'email': 'chitra@test.local',
      'phone': '9811110003',
      'availability_status': 'Available',
      'verificationStatus': 'REJECTED',
      'certificateStatus': 'REJECTED',
    },
    {
      'id': 'den-nocert',
      'user_id': 'u-4',
      'name': 'Dr. Deepak NoCert',
      'role': 'Dentist',
      'speciality': 'General Dentistry',
      'email': 'deepak@test.local',
      'phone': '9811110004',
      'availability_status': 'Unavailable',
      'verificationStatus': 'PENDING_VERIFICATION',
      'certificateStatus': 'NOT_UPLOADED',
    },
  ];

  final List<Map<String, dynamic>> publicPatientDoctors = [
    fullAdminDoctors.first,
  ];

  setUp(() {
    secureStore.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, (call) async {
      final args = Map<String, dynamic>.from(call.arguments ?? {});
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
        case 'readAll':
          return Map<String, String>.from(secureStore);
        default:
          return null;
      }
    });

    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    ApiService.debugRefreshAuthTokenOverride = null;
    ApiService.debugFetchAdminDentistsOverride = null;
    ApiService.debugFetchDentistsOverride = null;
  });

  tearDown(() {
    ApiService.debugRefreshAuthTokenOverride = null;
    ApiService.debugFetchAdminDentistsOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorageChannel, null);
  });

  test('Scenarios 1, 2, 3, 8 & 9: Fresh Admin login -> Close & Reopen -> Phone Restart preserves all DOCTOR + Dentist records across Approved, Pending, Rejected & Cert-Not-Uploaded', () async {
    int adminEndpointCalls = 0;
    int publicEndpointCalls = 0;
    final freshJwt = _makeJwt(expEpochSeconds: DateTime.now().add(const Duration(days: 5)).millisecondsSinceEpoch ~/ 1000);

    ApiService.debugFetchAdminDentistsOverride = () async {
      adminEndpointCalls++;
      expect(ApiService().currentToken, freshJwt, reason: 'Admin token must be restored BEFORE fetching admin doctors');
      return List<Map<String, dynamic>>.from(fullAdminDoctors);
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
      publicEndpointCalls++;
      return List<Map<String, dynamic>>.from(publicPatientDoctors);
    };

    // 1. Fresh Admin Login
    await SessionService().saveSession(
      token: freshJwt,
      refreshToken: 'refresh-admin-1',
      role: 'ADMIN',
      userId: 'admin-1',
      email: 'admin@gshealth.test',
      name: 'Main Admin',
    );
    final svc = PatientProblemService();
    svc.setAdminMode(true);
    await svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    final freshIds = svc.allDoctors.map((d) => d.id).toList();
    expect(freshIds, ['doc-approved', 'den-pending', 'doc-rejected', 'den-nocert']);
    expect(publicEndpointCalls, 0);

    // 2 & 3. Simulate Complete App Close / Phone Restart (in-memory wiped, only FlutterSecureStorage persists, plus stale Sub-Admin SharedPreferences)
    SharedPreferences.setMockInitialValues({
      'dentaguru_sub_admin_session': jsonEncode({
        'isSubAdminMode': true,
        'id': 'old-subadmin',
        'name': 'Stale Coordinator',
      }),
    });
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();
    svc.setAdminMode(false);

    // Restore session (just like SessionGateScreen / AdminDashboardScreen._initializeAdminDashboard)
    final restored = await SessionService().restoreAppSession();
    expect(restored, isNotNull);
    expect(restored!.role, 'ADMIN');
    expect(restored.refreshToken, 'refresh-admin-1');
    expect(svc.isAdminMode, isTrue, reason: 'Restored Main Admin mode must not be overwritten by stale SharedPreferences');
    expect(svc.isSubAdminMode, isFalse);

    await svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    final restartedIds = svc.allDoctors.map((d) => d.id).toList();
    expect(restartedIds, freshIds, reason: 'Doctors list after app/phone restart must match fresh login identically');
    expect(svc.allDoctors.map((d) => d.verificationStatus).toSet(), containsAll(['APPROVED', 'PENDING_VERIFICATION', 'REJECTED']));
    expect(adminEndpointCalls, greaterThanOrEqualTo(2));
    expect(publicEndpointCalls, 0);
  });

  test('Scenario 5: Expired JWT access token on app restart automatically refreshes via refreshToken without losing Admin session or doctors list', () async {
    final expiredJwt = _makeJwt(expEpochSeconds: DateTime.now().subtract(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000);
    final refreshedJwt = _makeJwt(expEpochSeconds: DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch ~/ 1000);
    int refreshCalls = 0;

    ApiService.debugRefreshAuthTokenOverride = (rt) async {
      refreshCalls++;
      expect(rt, 'valid-refresh-token');
      return {
        'success': true,
        'accessToken': refreshedJwt,
        'refreshToken': 'rotated-refresh-token',
      };
    };
    ApiService.debugFetchAdminDentistsOverride = () async {
      expect(ApiService().currentToken, refreshedJwt, reason: 'Admin doctors fetch must use the newly refreshed access token');
      return List<Map<String, dynamic>>.from(fullAdminDoctors);
    };

    await SessionService().saveSession(
      token: expiredJwt,
      refreshToken: 'valid-refresh-token',
      role: 'ADMIN',
      userId: 'admin-1',
      email: 'admin@gshealth.test',
    );

    // Simulate cold app restart
    SessionService().resetInMemoryCacheForTest();
    ApiService().clearAuthToken();

    final restored = await SessionService().ensureAuthenticatedSession();
    expect(restored, isNotNull);
    expect(restored!.token, refreshedJwt);
    expect(restored.refreshToken, 'rotated-refresh-token');
    expect(refreshCalls, 1);

    final svc = PatientProblemService();
    svc.setAdminMode(true);
    await svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    expect(svc.allDoctors.length, 4);
  });

  test('Scenarios 4, 6 & 7 + Race Guard: Out-of-order stale response cannot overwrite Admin list; Pull-to-refresh fetches latest; Logout & Login restores cleanly', () async {
    final validJwt = _makeJwt(expEpochSeconds: DateTime.now().add(const Duration(days: 5)).millisecondsSinceEpoch ~/ 1000);
    await SessionService().saveSession(
      token: validJwt,
      refreshToken: 'rt-2',
      role: 'ADMIN',
      userId: 'admin-1',
    );

    final svc = PatientProblemService();
    svc.setAdminMode(true);

    // Simulate an older slow request vs newer fast request (out-of-order arrival)
    final slowCompleter = Completer<List<dynamic>>();
    int fetchCount = 0;
    ApiService.debugFetchAdminDentistsOverride = () async {
      fetchCount++;
      if (fetchCount == 1) {
        return slowCompleter.future; // slow stale response
      }
      if (fetchCount == 2) {
        return List<Map<String, dynamic>>.from(fullAdminDoctors); // newer complete response
      }
      // 3rd call (pull-to-refresh / foreground resume) includes a newly registered doctor
      return [
        ...fullAdminDoctors,
        {
          'id': 'doc-new-pull',
          'user_id': 'u-5',
          'name': 'Dr. Ganesh NewlyAdded',
          'role': 'DOCTOR',
          'speciality': 'Neurology',
          'email': 'ganesh@test.local',
          'phone': '9811110005',
          'availability_status': 'Available',
          'verificationStatus': 'PENDING_VERIFICATION',
        },
      ];
    };

    // Start slow call #1, then immediately start newer call #2
    final call1 = svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    final call2 = svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    await call2;
    expect(svc.allDoctors.length, 4);

    // Now resolve older slow call #1 with truncated data -> MUST BE IGNORED
    slowCompleter.complete([fullAdminDoctors.first]);
    await call1;
    expect(svc.allDoctors.length, 4, reason: 'Older out-of-order response MUST NOT overwrite newer Admin doctors list');

    // Scenario 4 & 6: Foreground resume / Pull-to-refresh fetches latest list
    await svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    expect(svc.allDoctors.length, 5);
    expect(svc.allDoctors.any((d) => d.id == 'doc-new-pull'), isTrue);

    // Scenario 7: Logout -> Login restores clean full list
    await SessionService().clearSession();
    expect(SessionService().currentSession, isNull);
    await SessionService().saveSession(
      token: validJwt,
      refreshToken: 'rt-3',
      role: 'ADMIN',
      userId: 'admin-1',
    );
    svc.setAdminMode(true);
    await svc.syncDoctorsFromApi(adminView: true, forceRefresh: true);
    expect(svc.allDoctors.length, 5);
  });
}
