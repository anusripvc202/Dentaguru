import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugFetchNotificationsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  tearDown(() async {
    ApiService.debugFetchNotificationsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  test('1. Unregistered user (app opened without registration) NEVER sees Admin Review Completed or any patient notification', () async {
    final service = PatientProblemService();
    int fetchCalls = 0;

    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      fetchCalls++;
      return [
        {
          'id': 'e30c2ae9-7948-4447-a6b5-15a57b8db0cd',
          'recipient_role': 'Patient',
          'recipient_id': 'ALL',
          'title': '📋 Admin Review Completed',
          'message': 'Admin has reviewed your symptoms. A specialized doctor will be assigned shortly.',
          'read': false,
          'created_at': '2026-12-02T08:32:56.750526+00:00',
        },
      ];
    };

    await service.syncNotificationsFromApi(role: 'Patient');
    expect(fetchCalls, 0, reason: 'Unregistered user must not even fetch patient notifications');
    expect(service.getNotificationsForRole('Patient'), isEmpty);
  });

  test('2. Newly registered patient without symptoms NEVER sees legacy recipient_id=ALL Admin Review Completed notification', () async {
    final service = PatientProblemService();

    await SessionService().saveSession(
      token: 'jwt_new_pat',
      role: 'Patient',
      userId: 'pat-new-001',
      phone: '9100000010',
      name: 'New Patient',
    );
    service.updatePatientProfile(
      id: 'pat-new-001',
      name: 'New Patient',
      email: '',
      phone: '9100000010',
      age: '26',
      gender: 'Female',
      bloodGroup: 'O+',
      emergencyContact: '9100000010',
      city: 'Hyderabad',
      languages: const ['Telugu'],
      syncRemote: false,
    );

    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      expect(userId, 'pat-new-001');
      // Even if a stale cache or legacy response contained a wildcard 'ALL' row or another patient's row,
      // frontend filtering must strictly reject both.
      return [
        {
          'id': 'e30c2ae9-7948-4447-a6b5-15a57b8db0cd',
          'recipient_role': 'Patient',
          'recipient_id': 'ALL',
          'title': '📋 Admin Review Completed',
          'message': 'Admin has reviewed your symptoms. A specialized doctor will be assigned shortly.',
          'read': false,
          'created_at': '2026-12-02T08:32:56.750526+00:00',
        },
        {
          'id': 'notif-other-pat',
          'recipient_role': 'Patient',
          'recipient_id': 'pat-other-999',
          'title': '📋 Admin Review Completed',
          'message': 'Admin has reviewed your symptoms.',
          'read': false,
          'created_at': '2026-12-07T10:00:00.000Z',
        },
      ];
    };

    await service.syncNotificationsFromApi(role: 'Patient');
    expect(service.getNotificationsForRole('Patient'), isEmpty);
  });

  test('3, 4, 5, 6, 7, 8. Multi-patient isolation, logout/login clearing, and legitimate Admin Review Completed delivery', () async {
    final service = PatientProblemService();

    // --- Patient A logs in and receives legitimate Admin Review Completed after Admin reviews their symptoms ---
    await SessionService().saveSession(
      token: 'jwt_pat_a',
      role: 'Patient',
      userId: 'pat-a-100',
      phone: '9111111100',
      name: 'Patient A',
    );
    service.updatePatientProfile(
      id: 'pat-a-100',
      name: 'Patient A',
      email: '',
      phone: '9111111100',
      age: '32',
      gender: 'Male',
      bloodGroup: 'A+',
      emergencyContact: '9111111100',
      city: 'Hyderabad',
      languages: const ['English'],
      syncRemote: false,
    );

    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async {
      if (userId == 'pat-a-100') {
        return [
          {
            'id': 'notif-a-reviewed',
            'recipient_role': 'Patient',
            'recipient_id': 'pat-a-100',
            'title': '📋 Admin Review Completed',
            'message': 'Admin has reviewed your symptoms. A specialized doctor will be assigned shortly.',
            'read': false,
            'created_at': '2026-12-07T10:00:00.000Z',
          },
        ];
      }
      if (userId == 'pat-b-200') {
        return [
          {
            'id': 'notif-b-appt',
            'recipient_role': 'Patient',
            'recipient_id': 'pat-b-200',
            'title': '🎉 Appointment Confirmed',
            'message': 'Your appointment is confirmed.',
            'read': false,
            'created_at': '2026-12-07T10:15:00.000Z',
          },
        ];
      }
      return [];
    };

    await service.syncNotificationsFromApi(role: 'Patient');
    final patANotifs = service.getNotificationsForRole('Patient');
    expect(patANotifs.length, 1);
    expect(patANotifs.first.title, '📋 Admin Review Completed');
    expect(patANotifs.first.recipientId, 'pat-a-100');

    // --- Logout Patient A -> in-memory & cached notifications wiped cleanly ---
    await SessionService().clearSession();
    expect(service.getNotificationsForRole('Patient'), isEmpty);

    // --- Patient B logs in -> MUST NOT see Patient A's Admin Review Completed; sees ONLY Patient B's own notification ---
    await SessionService().saveSession(
      token: 'jwt_pat_b',
      role: 'Patient',
      userId: 'pat-b-200',
      phone: '9222222200',
      name: 'Patient B',
    );
    service.updatePatientProfile(
      id: 'pat-b-200',
      name: 'Patient B',
      email: '',
      phone: '9222222200',
      age: '29',
      gender: 'Female',
      bloodGroup: 'B+',
      emergencyContact: '9222222200',
      city: 'Chennai',
      languages: const ['Tamil'],
      syncRemote: false,
    );

    await service.syncNotificationsFromApi(role: 'Patient');
    final patBNotifs = service.getNotificationsForRole('Patient');
    expect(patBNotifs.length, 1);
    expect(patBNotifs.first.title, '🎉 Appointment Confirmed');
    expect(patBNotifs.any((n) => n.title.contains('Admin Review Completed')), isFalse);

    // --- Patient A logs back in -> sees ONLY their legitimate Admin Review Completed again ---
    await SessionService().clearSession();
    await SessionService().saveSession(
      token: 'jwt_pat_a_2',
      role: 'Patient',
      userId: 'pat-a-100',
      phone: '9111111100',
      name: 'Patient A',
    );
    service.updatePatientProfile(
      id: 'pat-a-100',
      name: 'Patient A',
      email: '',
      phone: '9111111100',
      age: '32',
      gender: 'Male',
      bloodGroup: 'A+',
      emergencyContact: '9111111100',
      city: 'Hyderabad',
      languages: const ['English'],
      syncRemote: false,
    );
    await service.syncNotificationsFromApi(role: 'Patient');
    final patARestored = service.getNotificationsForRole('Patient');
    expect(patARestored.length, 1);
    expect(patARestored.first.id, 'notif-a-reviewed');
  });
}
