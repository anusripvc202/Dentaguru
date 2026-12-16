import 'dart:convert';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAppointmentsOverride = null;

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAppointmentsOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  group('Phase 3 Problem Requests, Referrals & Assignments', () {
    test('submitProblem returns failure and creates NO phantom PR- record on HTTP 500', () async {
      await SessionService().saveSession(
        userId: 'pat-1',
        name: 'Anu',
        email: 'anu@gshealth.test',
        phone: '9000010001',
        role: 'Patient',
        token: 'tok-pat-1',
      );
      service.updatePatientProfile(
        id: 'pat-1',
        name: 'Anu',
        email: 'anu@gshealth.test',
        phone: '9000010001',
        age: '28',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9000010002',
        syncRemote: false,
      );

      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(jsonEncode({'success': false, 'message': 'Backend unavailable'}), 500);
      });

      final res = await service.submitProblem(
        problemCategory: 'Cardiology',
        problemDescription: 'Palpitations',
        severity: 'High',
      );

      expect(res['success'], isFalse);
      expect(service.requests, isEmpty);
    });

    test('deleteProblemRequest uses patient endpoint for Patient role and aborts on 403/500', () async {
      await SessionService().saveSession(
        userId: 'pat-1',
        name: 'Anu',
        email: 'anu@gshealth.test',
        phone: '9000010001',
        role: 'Patient',
        token: 'tok-pat-1',
      );
      service.updatePatientProfile(
        id: 'pat-1',
        name: 'Anu',
        email: 'anu@gshealth.test',
        phone: '9000010001',
        age: '28',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9000010002',
        syncRemote: false,
      );

      String? capturedDeletePath;
      int deleteStatus = 500;
      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/patient/problem-requests')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'request': {
                'id': 'prob-uuid-1',
                'patient_id': 'pat-1',
                'problem_category': 'Dental Pain',
                'status': 'PENDING_ADMIN_REVIEW',
              },
            }),
            201,
          );
        }
        if (request.method == 'DELETE') {
          capturedDeletePath = request.url.path;
          return http.Response(jsonEncode({'success': deleteStatus == 200}), deleteStatus);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/patient/problem-requests')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'requests': [
                {
                  'id': 'prob-uuid-1',
                  'patient_id': 'pat-1',
                  'problem_category': 'Dental Pain',
                  'status': 'PENDING_ADMIN_REVIEW',
                }
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final created = await service.submitProblem(
        problemCategory: 'Dental Pain',
        problemDescription: 'Molar ache',
        severity: 'Moderate',
      );
      expect(created['success'], isTrue);
      expect(service.requests.any((r) => r.id == 'prob-uuid-1'), isTrue);

      final failDelete = await service.deleteProblemRequest('prob-uuid-1');
      expect(failDelete, isFalse);
      expect(capturedDeletePath, contains('/patient/problem-requests/prob-uuid-1'));
      expect(service.requests.any((r) => r.id == 'prob-uuid-1'), isTrue);

      deleteStatus = 200;
      final okDelete = await service.deleteProblemRequest('prob-uuid-1');
      expect(okDelete, isTrue);
      expect(service.requests.any((r) => r.id == 'prob-uuid-1'), isFalse);
    });

    test('acceptReferralByDentist, acceptAppointmentByDoctor, rejectAppointmentByDoctor never lie on failure', () async {
      await SessionService().saveSession(
        userId: 'doc-user-1',
        name: 'Dr. Ravi',
        email: 'ravi@gshealth.test',
        phone: '9000010099',
        role: 'Doctor',
        token: 'tok-doc-1',
      );
      service.setDentistMode(true);

      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/dentist/problem-requests')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'requests': [
                {
                  'id': 'prob-assigned-1',
                  'patient_id': 'pat-1',
                  'patient_name': 'Anu',
                  'problem_category': 'Cardiology',
                  'status': 'DENTIST_ASSIGNED',
                  'assigned_doctor_id': 'doc-user-1',
                }
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': false, 'message': 'Forbidden'}), 403);
      });

      final r1 = await service.acceptReferralByDentist('prob-assigned-1');
      final r2 = await service.acceptAppointmentByDoctor('prob-assigned-1');
      final r3 = await service.rejectAppointmentByDoctor('prob-assigned-1', reason: 'Busy');
      expect(r1['success'], isFalse);
      expect(r2['success'], isFalse);
      expect(r3['success'], isFalse);
    });
  });
}
