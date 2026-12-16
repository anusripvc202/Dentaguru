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
    ApiService.debugFetchClinicAppointmentsOverride = null;

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchClinicAppointmentsOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  group('Phase 2 Appointments & Consultations Truthful Persistence', () {
    test('bookAppointment never creates synthetic APT- or Confirmed record on HTTP 500', () async {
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
      );

      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Database error while saving appointment'}),
          500,
        );
      });

      final futureDate = DateTime.now().add(const Duration(days: 2)).toIso8601String().split('T').first;
      final res = await service.bookAppointment(
        dentistId: 'doc-uuid-1',
        clinicId: 'clinic-uuid-1',
        date: futureDate,
        timeSlot: '10:00 AM',
        treatment: 'In-Person - Consultation',
        consultationMode: 'In-Person',
      );

      expect(res['success'], isFalse);
      expect(service.requests, isEmpty);
    });

    test('bookAppointment forwards requestId and persists backend ID & status cleanly', () async {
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
      );

      final futureDate = DateTime.now().add(const Duration(days: 2)).toIso8601String().split('T').first;
      Map<String, dynamic>? capturedBody;

      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/appointments')) {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Appointment request submitted successfully.',
              'appointment': {
                'id': 'appt-uuid-101',
                'patient_id': 'pat-1',
                'dentist_id': 'doc-uuid-1',
                'clinic_id': 'clinic-uuid-1',
                'request_id': 'prob-uuid-101',
                'date': '${futureDate}T00:00:00.000Z',
                'time_slot': '10:00 AM',
                'treatment': 'In-Person - Consultation',
                'status': 'PENDING',
              },
            }),
            201,
          );
        }
        if (request.method == 'GET' && request.url.path.endsWith('/appointments')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'appointments': [
                {
                  'id': 'appt-uuid-101',
                  'patient_id': 'pat-1',
                  'dentist_id': 'doc-uuid-1',
                  'clinic_id': 'clinic-uuid-1',
                  'date': '${futureDate}T00:00:00.000Z',
                  'time_slot': '10:00 AM',
                  'treatment': 'In-Person - Consultation',
                  'status': 'PENDING',
                }
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final res = await service.bookAppointment(
        dentistId: 'doc-uuid-1',
        clinicId: 'clinic-uuid-1',
        requestId: 'prob-uuid-101',
        date: futureDate,
        timeSlot: '10:00 AM',
        treatment: 'In-Person - Consultation',
        consultationMode: 'In-Person',
      );

      expect(res['success'], isTrue);
      expect(capturedBody?['clinicId'], 'clinic-uuid-1');
      expect(capturedBody?['requestId'], 'prob-uuid-101');
      expect(service.requests.any((r) => r.id == 'appt-uuid-101'), isTrue);
    });

    test('lifecycle mutations do NOT mutate local state on backend failure', () async {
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
      );

      final futureDate = DateTime.now().add(const Duration(days: 2)).toIso8601String().split('T').first;
      ApiService.debugFetchAppointmentsOverride = ({patientId, dentistId}) async => [
            {
              'id': 'appt-uuid-201',
              'patient_id': 'pat-1',
              'dentist_id': 'doc-uuid-1',
              'clinic_id': 'clinic-uuid-1',
              'date': '${futureDate}T00:00:00.000Z',
              'time_slot': '11:00 AM',
              'treatment': 'In-Person - Consultation',
              'status': 'CONFIRMED',
            }
          ];
      await service.syncAppointmentsFromApi();
      ApiService.debugFetchAppointmentsOverride = null;

      expect(service.requests.length, 1);

      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Server transition rejected'}),
          409,
        );
      });

      expect((await service.cancelAppointment('appt-uuid-201'))['success'], isFalse);
      expect((await service.startConsultation('appt-uuid-201'))['success'], isFalse);
      expect((await service.markConsultationDelayed('appt-uuid-201'))['success'], isFalse);
      expect((await service.markPatientNoShow('appt-uuid-201'))['success'], isFalse);
      expect(
        (await service.submitPatientDelayResponse(appointmentId: 'appt-uuid-201', action: 'WAIT'))['success'],
        isFalse,
      );
      expect((await service.confirmBookingByClinic('appt-uuid-201'))['success'], isFalse);
      expect((await service.cancelBookingByClinic('appt-uuid-201'))['success'], isFalse);

      final preserved = service.requests.firstWhere((r) => r.id == 'appt-uuid-201');
      expect(preserved.status.toUpperCase(), 'CONFIRMED');
    });

    test('syncAppointmentsFromApi purges stale appointments on 200 [] and preserves on 500', () async {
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
      );

      final futureDate = DateTime.now().add(const Duration(days: 2)).toIso8601String().split('T').first;
      ApiService.debugHttpClient = MockClient((request) async {
        if (request.url.path.endsWith('/appointments')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'appointments': [
                {
                  'id': 'appt-stale-1',
                  'patient_id': 'pat-1',
                  'dentist_id': 'doc-uuid-1',
                  'date': '${futureDate}T00:00:00.000Z',
                  'time_slot': '09:00 AM',
                  'treatment': 'Consultation',
                  'status': 'CONFIRMED',
                }
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });
      await service.syncAppointmentsFromApi();
      expect(service.requests.any((r) => r.id == 'appt-stale-1'), isTrue);

      // Transient HTTP 500 must NOT wipe cached appointments
      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(jsonEncode({'success': false}), 500);
      });
      await service.syncAppointmentsFromApi();
      expect(service.requests.any((r) => r.id == 'appt-stale-1'), isTrue);

      // Authoritative HTTP 200 [] MUST purge stale appointment
      ApiService.debugHttpClient = MockClient((request) async {
        return http.Response(jsonEncode({'success': true, 'appointments': []}), 200);
      });
      await service.syncAppointmentsFromApi();
      expect(service.requests.any((r) => r.id == 'appt-stale-1'), isFalse);
    });

    test('createMedicalRecord returns false on 500 and syncMedicalRecordsFromApi removes deleted server records', () async {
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
      );

      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/records')) {
          return http.Response(jsonEncode({'success': false, 'message': 'Unauthorized doctor'}), 403);
        }
        if (request.method == 'GET' && request.url.path.endsWith('/records')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'records': [
                {'id': 'rec-1', 'patientId': 'pat-1', 'title': 'Rx 1', 'category': 'Prescription'}
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final createFail = await ApiService().createMedicalRecord(
        patientId: 'pat-1',
        type: 'prescription',
        title: 'Rx Fail',
        subtitle: 'Sub',
        doctorName: 'Dr. Ravi',
        clinicName: 'City Care',
        items: const [],
      );
      expect(createFail['success'], isFalse);

      await service.syncMedicalRecordsFromApi();
      expect(service.medicalRecords.any((r) => r['id'] == 'rec-1'), isTrue);

      ApiService.debugHttpClient = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/records')) {
          return http.Response(jsonEncode({'success': true, 'records': []}), 200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });
      await service.syncMedicalRecordsFromApi();
      expect(service.medicalRecords.any((r) => r['id'] == 'rec-1'), isFalse);
    });
  });
}
