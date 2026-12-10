import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/constants/api_constants.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SupabaseService.resetForTesting();
    ApiService.debugHttpClient = null;
    ApiService().clearAuthToken();
    await SessionService().clearSession();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService().clearAuthToken();
    await SessionService().clearSession();
  });

  group('Migration 09 Pre-Execution Fixes — Express-Only Login (Zero Supabase GoTrue Session)', () {
    test('1. fetchPatientProblemRequests uses Express API first with Express-only JWT and no GoTrue session', () async {
      // Confirm Supabase is NOT initialized / no GoTrue session exists
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.safeClient, isNull);

      await SessionService().saveSession(
        userId: '44444444-4444-4444-8444-444444444444',
        name: 'Patient Express',
        email: 'patient@gshealth.test',
        phone: '+919999999999',
        role: 'Patient',
        token: 'express_only_patient_jwt',
      );
      ApiService().setAuthToken('express_only_patient_jwt');

      String? capturedAuthHeader;
      String? capturedPath;
      ApiService.debugHttpClient = MockClient((req) async {
        capturedAuthHeader = req.headers['Authorization'];
        capturedPath = req.url.path;
        return http.Response(
          jsonEncode({
            'success': true,
            'requests': [
              {
                'id': 'req-101',
                'patient_id': '44444444-4444-4444-8444-444444444444',
                'problem_category': 'Cardiology',
                'status': 'PENDING_ADMIN_REVIEW',
              },
            ],
          }),
          200,
        );
      });

      final results = await ApiService().fetchPatientProblemRequests(
        patientId: '44444444-4444-4444-8444-444444444444',
      );

      expect(capturedPath, endsWith('/patient/problem-requests'));
      expect(capturedAuthHeader, equals('Bearer express_only_patient_jwt'));
      expect(results.length, equals(1));
      expect(results.first['id'], equals('req-101'));
    });

    test('2. createProblemRequest calls Express primary and preserves preferredDoctorId & preferredDoctorName', () async {
      ApiService().setAuthToken('express_only_patient_jwt');

      Map<String, dynamic>? sentBody;
      String? capturedAuth;
      ApiService.debugHttpClient = MockClient((req) async {
        capturedAuth = req.headers['Authorization'];
        sentBody = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({
            'success': true,
            'request': {
              'id': 'req-direct-1',
              'status': 'DENTIST_ASSIGNED',
              'suggested_dentist_id': sentBody?['preferredDoctorId'],
            },
          }),
          201,
        );
      });

      final res = await ApiService().createProblemRequest(
        problemCategory: 'Cardiology Consultation',
        problemDescription: 'Need Dr. Alpha',
        preferredDoctorId: '66666666-6666-4666-8666-dddddddddddd',
        preferredDoctorName: 'Dr. Alpha',
        preferredDoctorClinic: 'Sunrise Clinic',
      );

      expect(capturedAuth, equals('Bearer express_only_patient_jwt'));
      expect(sentBody?['preferredDoctorId'], equals('66666666-6666-4666-8666-dddddddddddd'));
      expect(sentBody?['preferredDoctorName'], equals('Dr. Alpha'));
      expect(sentBody?['preferredDoctorClinic'], equals('Sunrise Clinic'));
      expect(res['success'], isTrue);
      expect(res['request']['suggested_dentist_id'], equals('66666666-6666-4666-8666-dddddddddddd'));
    });

    test('3. updateAdminProfile & updateClinicManagerProfile route strictly via Express with allowlisted fields only', () async {
      ApiService().setAuthToken('express_admin_jwt');
      Map<String, dynamic>? adminBody;
      String? adminPath;
      String? adminMethod;

      ApiService.debugHttpClient = MockClient((req) async {
        adminPath = req.url.path;
        adminMethod = req.method;
        adminBody = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({
            'success': true,
            'user': {
              'id': '11111111-1111-4111-8111-111111111111',
              'name': adminBody?['name'],
              'phone': adminBody?['phone'],
              'location': adminBody?['location'],
              'role': 'Admin',
            },
          }),
          200,
        );
      });

      final adminRes = await ApiService().updateAdminProfile(
        name: 'Updated Admin',
        phone: '+91 9876543210',
        location: 'Hyderabad HQ',
      );
      expect(adminMethod, equals('PUT'));
      expect(adminPath, endsWith('/auth/admin/profile'));
      expect(adminBody?.keys.toSet(), equals({'name', 'phone', 'location'}));
      expect(adminBody?.containsKey('role'), isFalse);
      expect(adminBody?.containsKey('permissions'), isFalse);
      expect(adminBody?.containsKey('status'), isFalse);
      expect(adminRes['success'], isTrue);

      ApiService().setAuthToken('express_clinic_jwt');
      Map<String, dynamic>? clinicBody;
      String? clinicPath;
      ApiService.debugHttpClient = MockClient((req) async {
        clinicPath = req.url.path;
        clinicBody = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({
            'success': true,
            'user': {
              'id': '33333333-3333-4333-8333-333333333333',
              'name': clinicBody?['name'],
              'phone': clinicBody?['phone'],
              'location': clinicBody?['location'],
              'role': 'Clinic',
            },
          }),
          200,
        );
      });

      final clinicRes = await ApiService().updateClinicManagerProfile(
        name: 'Updated Clinic Mgr',
        phone: '+91 9123456789',
        location: 'Mumbai West',
      );
      expect(clinicPath, endsWith('/auth/clinic/profile'));
      expect(clinicBody?.keys.toSet(), equals({'name', 'phone', 'location'}));
      expect(clinicRes['success'], isTrue);
    });

    test('4. declineReferralByDentist calls Express decline endpoint and surfaces truthful failure vs success', () async {
      ApiService().setAuthToken('express_doctor_jwt');
      final service = PatientProblemService();

      // Backend rejects (e.g., 403 unauthorized doctor)
      ApiService.debugHttpClient = MockClient((req) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Access Denied: Not assigned to you.'}),
          403,
        );
      });

      final denied = await service.declineReferralByDentist('req-999', reason: 'Out of city');
      expect(denied['success'], isFalse);
      expect(denied['statusCode'], equals(403));

      // Backend accepts decline
      String? declinePath;
      String? declineMethod;
      Map<String, dynamic>? declineBody;
      ApiService.debugHttpClient = MockClient((req) async {
        declinePath = req.url.path;
        declineMethod = req.method;
        declineBody = Map<String, dynamic>.from(jsonDecode(req.body) as Map);
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Consultation request declined and returned to admin pool.',
            'request': {'id': 'req-999', 'status': 'PENDING_ADMIN_REVIEW'},
          }),
          200,
        );
      });

      final ok = await service.declineReferralByDentist('req-999', reason: 'Out of city');
      expect(declineMethod, equals('PATCH'));
      expect(declinePath, endsWith('/problem-requests/req-999/decline'));
      expect(declineBody?['reason'], equals('Out of city'));
      expect(ok['success'], isTrue);
    });

    test('5. Trusted backend notification flows: Clinic Ad Request, Record Share, and blocked direct client notification insert', () async {
      // Direct client notification INSERT must remain blocked
      final blockedDirect = await ApiService().createInAppNotification(
        recipientRole: 'Admin',
        recipientId: 'ALL_ADMINS',
        title: 'Direct Attempt',
        message: 'Should be blocked',
      );
      expect(blockedDirect, isFalse);

      // Clinic Ad Request routes via Express POST /clinics/ad-requests
      ApiService().setAuthToken('express_clinic_jwt');
      String? adPath;
      ApiService.debugHttpClient = MockClient((req) async {
        adPath = req.url.path;
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Sponsored banner request submitted.',
            'notification': {'recipient_id': 'ALL_ADMINS', 'type': 'CLINIC_AD_REQUEST'},
          }),
          201,
        );
      });

      final adRes = await PatientProblemService().submitClinicAdRequest(
        clinicName: 'Sunrise Clinic',
        headline: 'Dental Camp',
        targetAudience: 'Hyderabad',
        notes: 'Weekend promo',
      );
      expect(adPath, endsWith('/clinics/ad-requests'));
      expect(adRes['success'], isTrue);

      // Record sharing routes via Express POST /records/share (server sends RECORD_SHARED notification)
      ApiService().setAuthToken('express_patient_jwt');
      String? sharePath;
      ApiService.debugHttpClient = MockClient((req) async {
        sharePath = req.url.path;
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Successfully shared 1 record(s) with Dr. Alpha.',
            'records': [
              {'id': 'rec-1', 'title': 'X-Ray'}
            ],
          }),
          200,
        );
      });

      final shareRes = await ApiService().shareDentalRecordsWithDoctor(
        patientId: '44444444-4444-4444-8444-444444444444',
        patientName: 'Patient Express',
        recordIds: ['rec-1'],
        doctorId: '66666666-6666-4666-8666-dddddddddddd',
        doctorName: 'Dr. Alpha',
      );
      expect(sharePath, endsWith('/records/share'));
      expect(shareRes['success'], isTrue);
    });

    test('6. loginUser calls Express /auth/login first on localhost even with empty password and OTP', () async {
      // Confirm Supabase is uninitialized (any direct anonymous users lookup would fail)
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.safeClient, isNull);
      // Confirm localhost backend flag is active in test environment
      expect(ApiConstants.isUsingLocalhostBackend, isTrue);

      final List<String> hitPaths = [];
      ApiService.debugHttpClient = MockClient((req) async {
        hitPaths.add('${req.method} ${req.url.path}');
        return http.Response(
          jsonEncode({
            'success': true,
            'accessToken': 'express_localhost_jwt',
            'user': {
              'id': '44444444-4444-4444-8444-444444444444',
              'name': 'Localhost Patient',
              'phone': '+919876543210',
              'role': 'Patient',
            },
          }),
          200,
        );
      });

      final res = await ApiService().loginUser(
        phone: '9876543210',
        password: '',
        otp: '',
        role: 'Patient',
      );

      expect(hitPaths, contains('POST /api/v1/auth/login'));
      expect(res['success'], isTrue);
      expect(res['data']['accessToken'], equals('express_localhost_jwt'));
    });

    test('7. Removed users.device_token & legacy write fallbacks route via Express and fail cleanly without false success', () async {
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.safeClient, isNull);
      ApiService().setAuthToken('express_admin_jwt');

      final List<String> capturedRequests = [];
      ApiService.debugHttpClient = MockClient((req) async {
        capturedRequests.add('${req.method} ${req.url.path}');
        return http.Response(
          jsonEncode({'success': false, 'message': 'Simulated Express failure'}),
          500,
        );
      });

      // 1. updatePatientProfileApi -> Express PUT /auth/patient/profile, fails cleanly
      final patProfileFail = await ApiService().updatePatientProfileApi(
        patientId: '44444444-4444-4444-8444-444444444444',
        name: 'Updated Name',
        client: ApiService.debugHttpClient,
      );
      expect(patProfileFail['success'], isFalse);

      // 2. registerUser -> Express POST /auth/register, fails cleanly (no direct users.insert)
      final regFail = await ApiService().registerUser(
        name: 'New Patient',
        phone: '9876500001',
        role: 'Patient',
      );
      expect(regFail['success'], isFalse);
      expect(regFail['statusCode'], equals(500));

      // 3. createSubAdmin -> Express POST /admin/sub-admins, fails cleanly
      final createSubFail = await ApiService().createSubAdmin(
        name: 'Coord A',
        phone: '9876500002',
      );
      expect(createSubFail['success'], isFalse);

      // 4. updateSubAdmin, toggleSubAdminStatus, updateSubAdminPermissions -> Express only
      final updSubFail = await ApiService().updateSubAdmin(
        id: '22222222-2222-4222-8222-222222222222',
        name: 'Coord Updated',
      );
      expect(updSubFail['success'], isFalse);

      final toggleFail = await ApiService().toggleSubAdminStatus(
        '22222222-2222-4222-8222-222222222222',
        status: 'INACTIVE',
      );
      expect(toggleFail, isFalse);

      final permFail = await ApiService().updateSubAdminPermissions(
        '22222222-2222-4222-8222-222222222222',
        ['PATIENT_VIEW'],
      );
      expect(permFail['success'], isFalse);

      // 5. createPatientReferral -> Express POST /referrals, fails cleanly (no direct referrals/users insert)
      final refFail = await ApiService().createPatientReferral(
        referredPatientName: 'Friend One',
        referredPatientMobile: '9876500003',
        referredPatientAge: '30',
        referredPatientGender: 'Male',
        referredPatientCity: 'Hyderabad',
        referredPatientPincode: '500001',
        referredPatientLocation: 'Hyderabad',
        requiredSpecialist: 'Cardiology',
        clinicalComplaint: 'Checkup',
        doctorId: '66666666-6666-4666-8666-dddddddddddd',
      );
      expect(refFail['success'], isFalse);

      // 6. updateDoctorProfileWithResult -> Express PUT /doctors/:id/profile, NEVER returns success on failure
      final docProfFail = await ApiService().updateDoctorProfileWithResult(
        '66666666-6666-4666-8666-dddddddddddd',
        {'name': 'Dr. Updated', 'profilePhoto': 'https://cdn.example/pic.jpg'},
      );
      expect(docProfFail['success'], isFalse);
      expect(docProfFail['statusCode'], equals(500));

      // 7. Doctor availability endpoints hit Express first and never query/update users.device_token
      final availFail = await ApiService().fetchDoctorAvailability(
        dentistId: '66666666-6666-4666-8666-dddddddddddd',
        date: '2026-12-20',
      );
      expect(availFail['success'], isFalse);
      final saveAvailFail = await ApiService().saveDoctorAvailability(
        dentistId: '66666666-6666-4666-8666-dddddddddddd',
        date: '2026-12-20',
        dayOfWeek: 'Sunday',
        startTime: '09:00 AM',
        endTime: '05:00 PM',
        slotDurationMinutes: 30,
        slots: const ['09:00 AM'],
        workingDays: const ['Monday', 'Tuesday'],
      );
      expect(saveAvailFail['success'], isFalse);

      // Also verify HTTP 200 with {success: false} is NOT coerced to success: true
      ApiService.debugHttpClient = MockClient((req) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'User profile sync failed'}),
          200,
        );
      });
      final docProfLogicalFail = await ApiService().updateDoctorProfileWithResult(
        '66666666-6666-4666-8666-dddddddddddd',
        {'name': 'Dr. Updated'},
      );
      expect(docProfLogicalFail['success'], isFalse);

      expect(capturedRequests, contains('PUT /api/v1/auth/patient/profile'));
      expect(capturedRequests, contains('POST /api/v1/auth/register'));
      expect(capturedRequests, contains('POST /api/v1/admin/sub-admins'));
      expect(capturedRequests, contains('PUT /api/v1/admin/sub-admins/22222222-2222-4222-8222-222222222222'));
      expect(capturedRequests, contains('PATCH /api/v1/admin/sub-admins/22222222-2222-4222-8222-222222222222/status'));
      expect(capturedRequests, contains('PUT /api/v1/admin/sub-admins/22222222-2222-4222-8222-222222222222/permissions'));
      expect(capturedRequests, contains('POST /api/v1/referrals'));
      expect(capturedRequests, contains('PUT /api/v1/doctors/66666666-6666-4666-8666-dddddddddddd/profile'));
      expect(capturedRequests, contains('GET /api/v1/doctor-availability'));
      expect(capturedRequests, contains('POST /api/v1/doctor-availability'));

      // Static check: ensure api_service.dart contains zero direct users.device_token queries or updates
      final apiServiceFile = File('lib/core/services/api_service.dart');
      expect(apiServiceFile.existsSync(), isTrue);
      final source = apiServiceFile.readAsStringSync();
      expect(source.contains(".from('users').select('device_token')"), isFalse);
      expect(source.contains(".from('users').select('id, device_token')"), isFalse);
      expect(source.contains(".from('users').update({'device_token'"), isFalse);
    });

    test('8. PatientProblemService markAdminReviewed, assignDoctorToRequest, and acceptReferralByDentist call Express first', () async {
      expect(SupabaseService.isInitialized, isFalse);
      expect(SupabaseService.safeClient, isNull);
      ApiService().setAuthToken('express_admin_jwt');

      final service = PatientProblemService();
      await service.clearAllDataAndStorage();

      const reqId = 'req-express-first-1';
      service.addTestRequest(
        PatientConsultationRequest(
          id: reqId,
          patientId: '44444444-4444-4444-8444-444444444444',
          patientName: 'Patient One',
          patientPhone: '+919999999999',
          problemCategory: 'Cardiology',
          problemDescription: 'Chest tightness',
          severity: 'High',
          status: 'Submitted',
          submittedAt: DateTime.now(),
        ),
      );

      final List<String> calls = [];
      ApiService.debugHttpClient = MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path.endsWith('/review')) {
          return http.Response(jsonEncode({'success': true, 'request': {'id': reqId, 'status': 'ADMIN_REVIEWED'}}), 200);
        }
        if (req.url.path.endsWith('/suggest-dentist')) {
          return http.Response(jsonEncode({'success': true, 'request': {'id': reqId, 'status': 'DENTIST_ASSIGNED'}}), 200);
        }
        if (req.url.path.endsWith('/appointments/$reqId/accept')) {
          // Simulate non-appointment problem request -> triggers /problem-requests/:id/accept
          return http.Response(jsonEncode({'success': false, 'message': 'Not an appointment'}), 404);
        }
        if (req.url.path.endsWith('/problem-requests/$reqId/accept')) {
          return http.Response(jsonEncode({'success': true, 'confirmedTimeSlot': '11:00 AM'}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'requests': [], 'appointments': [], 'notifications': []}), 200);
      });

      await service.markAdminReviewed(reqId, notes: 'Symptoms triaged');
      expect(calls, contains('PATCH /api/v1/admin/problem-requests/$reqId/review'));

      final doc = DoctorModel(
        id: '66666666-6666-4666-8666-dddddddddddd',
        name: 'Dr. Alpha',
        specialty: 'Cardiology',
        qualification: 'MD',
        experienceYears: 8,
        rating: 4.9,
        reviewCount: 10,
        clinicName: 'Sunrise Clinic',
        phone: '+919111111111',
        email: 'alpha@gshealth.test',
        status: 'Available',
        nextAvailableSlots: const ['11:00 AM'],
        consultationFee: '₹500',
      );
      await service.assignDoctorToRequest(
        requestId: reqId,
        doctor: doc,
        adminNotes: 'Assigned cardiologist',
      );
      expect(calls, contains('POST /api/v1/problem-requests/$reqId/suggest-dentist'));

      await service.acceptReferralByDentist(reqId, timeSlot: '11:00 AM', date: '2026-12-15');
      expect(calls, contains('PATCH /api/v1/appointments/$reqId/accept'));
      expect(calls, contains('PATCH /api/v1/problem-requests/$reqId/accept'));
    });
  });
}
