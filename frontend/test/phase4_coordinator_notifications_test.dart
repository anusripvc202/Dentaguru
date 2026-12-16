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
    ApiService.debugFetchNotificationsOverride = null;

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchNotificationsOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  group('Phase 4 Coordinator & Notifications Truthful Sync', () {
    test('updateCoordinatorRequestStatus does NOT mutate local state on backend 400/500', () async {
      await SessionService().saveSession(
        userId: 'coord-1',
        name: 'Coord Hyd',
        email: 'coord@gshealth.test',
        phone: '9000010011',
        role: 'COORDINATOR',
        token: 'tok-coord-1',
      );

      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/admin/problem-requests')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'requests': [
                {
                  'id': 'prob-c-1',
                  'patient_id': 'pat-1',
                  'patient_name': 'Ravi',
                  'problem_category': 'Dental Care',
                  'status': 'PENDING_ADMIN_REVIEW',
                  'admin_notes': 'Initial note',
                }
              ],
            }),
            200,
          );
        }
        if (request.method == 'PATCH' && request.url.path.contains('/coordinator-status')) {
          return http.Response(
            jsonEncode({'success': false, 'message': 'District access denied'}),
            403,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      service.setSubAdminSession(
        id: 'coord-1',
        name: 'Coord Hyd',
        email: 'coord@gshealth.test',
        phone: '9000010011',
        permissions: const ['VIEW_PROBLEMS', 'UPDATE_COORDINATOR_STATUS'],
      );
      await service.syncProblemRequestsFromApi();

      final failRes = await service.updateCoordinatorRequestStatus(
        requestId: 'prob-c-1',
        status: 'Contacting Patient',
        followUpNote: 'Called once',
      );
      expect(failRes['success'], isFalse);
      final req = service.requests.firstWhere((r) => r.id == 'prob-c-1');
      expect(req.status, isNot('Contacting Patient'));
      expect(req.adminNotes, 'Initial note');
    });

    test('deleteDoctor aborts without removing doctor locally when backend fails', () async {
      service.registerDoctor(
        id: 'doc-del-1',
        name: 'Dr. Keep',
        email: 'keep@gshealth.test',
        phone: '9000010055',
        licenseNumber: 'LIC-KEEP-1',
        specialty: 'General Dentistry',
        clinicName: 'Keep Clinic',
        experienceYears: 5,
        skipApiRegister: true,
        setAsCurrentDoctor: false,
      );
      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(jsonEncode({'success': false, 'message': 'Has active visits'}), 409);
      });

      final deleted = await service.deleteDoctor('doc-del-1');
      expect(deleted, isFalse);
      expect(service.allDoctors.any((d) => d.id == 'doc-del-1'), isTrue);
    });

    test('syncNotificationsFromApi clears previous doctor notifications on switch & emits zero synthetic REF-NOTIF/REQ-NOTIF', () async {
      await SessionService().saveSession(
        userId: 'doc-a',
        name: 'Dr. A',
        email: 'a@gshealth.test',
        phone: '9000010001',
        role: 'Doctor',
        token: 'tok-doc-a',
      );
      service.setDentistMode(true);
      ApiService.debugFetchNotificationsOverride = ({role, userId}) async => [
            {
              'id': 'notif-a-1',
              'recipient_role': 'Dentist',
              'recipient_id': 'doc-a',
              'title': 'For Doc A',
              'message': 'Only Doc A',
              'read': false,
              'created_at': '2026-12-16T10:00:00.000Z',
            }
          ];
      await service.syncNotificationsFromApi(role: 'Dentist', userId: 'doc-a', forceRefresh: true);
      expect(service.getNotificationsForRole('Dentist').any((n) => n.id == 'notif-a-1'), isTrue);

      // Switch to Doctor B with empty notifications: Doctor A notifications & synthetic prefixes must vanish
      await SessionService().saveSession(
        userId: 'doc-b',
        name: 'Dr. B',
        email: 'b@gshealth.test',
        phone: '9000010002',
        role: 'Doctor',
        token: 'tok-doc-b',
      );
      ApiService.debugFetchNotificationsOverride = ({role, userId}) async => [
            {
              'id': 'notif-b-1',
              'recipient_role': 'Dentist',
              'recipient_id': 'doc-b',
              'title': 'For Doc B',
              'message': 'Only Doc B',
              'read': false,
              'created_at': '2026-12-16T10:05:00.000Z',
            }
          ];
      await service.syncNotificationsFromApi(role: 'Dentist', userId: 'doc-b', forceRefresh: true);
      final bList = service.getNotificationsForRole('Dentist');
      expect(bList.any((n) => n.id == 'notif-a-1'), isFalse);
      expect(bList.any((n) => n.id == 'notif-b-1'), isTrue);
      expect(bList.any((n) => n.id.startsWith('REF-NOTIF-') || n.id.startsWith('REQ-NOTIF-')), isFalse);
    });
  });
}
