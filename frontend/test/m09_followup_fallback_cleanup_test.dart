import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/session_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    await SessionService().clearSession();
  });

  group('Migration 09 Follow-up Cleanup — Static & Runtime Verification', () {
    test('1. Static audit: zero direct Supabase writes on M09 tables, zero zero-grant table queries, zero service_role secrets', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue);

      const m09Tables = [
        'users',
        'appointments',
        'medical_records',
        'patient_problem_requests',
        'dentist_suggestions',
        'referrals',
        'notifications',
        'patient_assignment_history',
        'audit_logs',
        'permission_change_history',
        'sub_admin_permissions',
        'sub_admin_districts',
        'appointment_status_history',
      ];
      const zeroGrantTables = [
        'sub_admin_permissions',
        'sub_admin_districts',
        'patient_assignment_history',
        'audit_logs',
        'permission_change_history',
        'appointment_status_history',
      ];

      final writeRegex = RegExp(
        r"\.from\('(" + m09Tables.join('|') + r")'\)\s*\.(insert|update|upsert|delete)",
        multiLine: true,
      );
      final zeroGrantRegex = RegExp(
        r"\.from\('(" + zeroGrantTables.join('|') + r")'\)",
        multiLine: true,
      );
      final serviceRoleSecretRegex = RegExp(r'SUPABASE_SERVICE_ROLE_KEY|sb_secret_', caseSensitive: false);

      final writeHits = <String>[];
      final zeroGrantHits = <String>[];
      final secretHits = <String>[];

      for (final entity in libDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final content = entity.readAsStringSync();
        for (final m in writeRegex.allMatches(content)) {
          writeHits.add('${entity.path}: ${m.group(0)}');
        }
        for (final m in zeroGrantRegex.allMatches(content)) {
          zeroGrantHits.add('${entity.path}: ${m.group(0)}');
        }
        for (final m in serviceRoleSecretRegex.allMatches(content)) {
          secretHits.add('${entity.path}: ${m.group(0)}');
        }
      }

      expect(writeHits, isEmpty, reason: 'Unexpected direct Supabase write on Migration 09 table: $writeHits');
      expect(zeroGrantHits, isEmpty, reason: 'Unexpected query on zero-grant table: $zeroGrantHits');
      expect(secretHits, isEmpty, reason: 'Unexpected service_role credential reference in Flutter code: $secretHits');
    });

    test('2. Express-offline / HTTP 500 returns truthful failure (never false success) across all cleaned methods', () async {
      await SessionService().saveSession(
        userId: 'admin-1',
        name: 'Main Admin',
        phone: '7013245861',
        role: 'Admin',
        token: 'express_admin_jwt',
      );

      ApiService.debugHttpClient = MockClient((request) async {
        throw http.ClientException('Backend unreachable');
      });

      final api = ApiService();

      expect(await api.deleteSubAdmin('sub-1'), isFalse);

      final apptCreate = await api.createAppointment(
        patientId: 'pat-1',
        dentistId: 'doc-1',
        date: '2026-12-20',
        timeSlot: '10:00 AM',
        treatment: 'Consultation',
      );
      expect(apptCreate['success'], isFalse);

      expect((await api.acceptAppointment('appt-1'))['success'], isFalse);
      expect((await api.rejectAppointment('appt-1', reason: 'Busy'))['success'], isFalse);
      expect(
        (await api.rescheduleAppointment(appointmentId: 'appt-1', date: '2026-12-21', timeSlot: '11:00 AM'))['success'],
        isFalse,
      );
      expect((await api.cancelAppointment('appt-1'))['success'], isFalse);

      final uploadRes = await api.uploadPatientDentalRecord(
        patientId: 'pat-1',
        patientName: 'Test Patient',
        title: 'Lab Report',
        category: 'Lab Report',
        description: 'Blood work',
        fileName: 'report.pdf',
        fileType: 'pdf',
        mimeType: 'application/pdf',
        fileSize: 16,
        fileBytes: Uint8List.fromList([1, 2, 3, 4]),
      );
      expect(uploadRes['success'], isFalse);

      final createRecRes = await api.createMedicalRecord(
        patientId: 'pat-1',
        type: 'prescription',
        title: 'Rx',
        subtitle: 'Amoxicillin',
        doctorName: 'Dr. Test',
        clinicName: 'Clinic A',
        items: const [],
      );
      expect(createRecRes['success'], isFalse);

      final probRes = await api.createProblemRequest(
        problemCategory: 'General',
        problemDescription: 'Toothache',
      );
      expect(probRes['success'], isFalse);

      expect((await api.acceptPatientReferral('ref-1'))['success'], isFalse);
      expect((await api.rejectPatientReferral('ref-1'))['success'], isFalse);
      expect((await api.updatePatientReferralStatus('ref-1', status: 'Contacted'))['success'], isFalse);

      expect(await api.markNotificationAsRead('notif-1'), isFalse);

      expect(await api.fetchSubAdminDistricts('sub-1'), isEmpty);
      expect((await api.assignSubAdminDistricts('sub-1', ['dist-1']))['success'], isFalse);
      expect(await api.removeSubAdminDistrict('sub-1', 'dist-1'), isFalse);

      expect(await api.fetchSubAdminAssignmentHistory('sub-1'), isEmpty);
      expect((await api.assignPatientToDoctor(patientId: 'pat-1', dentistId: 'doc-1'))['success'], isFalse);
      final histRes = await api.fetchAssignmentHistory(patientId: 'pat-1');
      expect(histRes['success'], isFalse);
      expect(histRes['history'], isEmpty);
      expect(await api.fetchPatientAssignmentTimeline('pat-1'), isEmpty);
    });

    test('3. Express API primary flows succeed cleanly across Patient, Doctor, Main Admin & Sub-Admin operations', () async {
      await SessionService().saveSession(
        userId: 'admin-1',
        name: 'Main Admin',
        phone: '7013245861',
        role: 'Admin',
        token: 'express_admin_jwt',
      );

      final seenRequests = <String>[];
      ApiService.debugHttpClient = MockClient((request) async {
        seenRequests.add('${request.method} ${request.url.path}');
        if (request.method == 'POST' && request.url.path.endsWith('/appointments')) {
          return http.Response(jsonEncode({'success': true, 'appointment': {'id': 'appt-99'}}), 201);
        }
        if (request.method == 'PATCH' && request.url.path.endsWith('/appointments/appt-99/accept')) {
          return http.Response(jsonEncode({'success': true, 'status': 'CONFIRMED'}), 200);
        }
        if (request.method == 'POST' && request.url.path.endsWith('/records')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'record': {
                'id': 'rec-99',
                'patient_id': 'pat-1',
                'diagnosis': 'Lab Report',
                'notes': '{}',
                'created_at': '2026-12-10T10:00:00Z',
              }
            }),
            201,
          );
        }
        if (request.method == 'DELETE' && request.url.path.endsWith('/admin/sub-admins/sub-9')) {
          return http.Response(jsonEncode({'success': true}), 200);
        }
        if (request.method == 'POST' && request.url.path.endsWith('/admin/sub-admins/sub-9/districts')) {
          return http.Response(jsonEncode({'success': true, 'districts': [{'id': 'd1'}]}), 200);
        }
        if (request.method == 'POST' && request.url.path.endsWith('/patient-assignments')) {
          return http.Response(jsonEncode({'success': true, 'assignment': {'id': 'asgn-1'}}), 201);
        }
        if (request.method == 'PATCH' && request.url.path.endsWith('/referrals/ref-9/accept')) {
          return http.Response(jsonEncode({'success': true, 'referral': {'id': 'ref-9', 'status': 'Accepted'}}), 200);
        }
        if (request.method == 'PUT' && request.url.path.endsWith('/notifications/notif-9/read')) {
          return http.Response(jsonEncode({'success': true}), 200);
        }
        return http.Response(jsonEncode({'success': false, 'message': 'Unexpected route'}), 404);
      });

      final api = ApiService();

      expect(
        (await api.createAppointment(
          patientId: 'pat-1',
          dentistId: 'doc-1',
          date: '2026-12-20',
          timeSlot: '10:00 AM',
          treatment: 'Checkup',
        ))['success'],
        isTrue,
      );
      expect((await api.acceptAppointment('appt-99'))['success'], isTrue);
      expect(
        (await api.uploadPatientDentalRecord(
          patientId: 'pat-1',
          patientName: 'Test Patient',
          title: 'Lab Report',
          category: 'Lab Report',
          description: 'CBC',
          fileName: 'cbc.pdf',
          fileType: 'pdf',
          mimeType: 'application/pdf',
          fileSize: 10,
          fileBytes: Uint8List.fromList([1, 2, 3]),
        ))['success'],
        isTrue,
      );
      expect(await api.deleteSubAdmin('sub-9'), isTrue);
      expect((await api.assignSubAdminDistricts('sub-9', ['d1']))['success'], isTrue);
      expect((await api.assignPatientToDoctor(patientId: 'pat-1', dentistId: 'doc-1'))['success'], isTrue);
      expect((await api.acceptPatientReferral('ref-9', confirmedTimeSlot: '10:00 AM'))['success'], isTrue);
      expect(await api.markNotificationAsRead('notif-9'), isTrue);

      expect(seenRequests.length, 8);
    });
  });
}
