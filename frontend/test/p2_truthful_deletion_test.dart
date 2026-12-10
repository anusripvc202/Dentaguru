import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/services/supabase_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    SupabaseService.resetForTesting();
    ApiService.debugHttpClient = null;
    ApiService().clearAuthToken();
    await SessionService().clearSession();
    await PatientProblemService().clearAllDataAndStorage();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService().clearAuthToken();
    await SessionService().clearSession();
  });

  group('P2 — Truthful Express-First Deletion & Zero Local Wipe on Failure', () {
    test('1. Express-offline / 500 deletion calls return false without false success (deleteDoctor, deleteClinic, deleteReferral, deleteProblemRequest)', () async {
      expect(SupabaseService.isInitialized, isFalse);
      ApiService().setAuthToken('express_admin_jwt');

      final List<String> requests = [];
      ApiService.debugHttpClient = MockClient((req) async {
        requests.add('${req.method} ${req.url.path}');
        return http.Response(jsonEncode({'success': false, 'message': 'Server offline'}), 500);
      });

      expect(await ApiService().deleteDoctor('doc-101'), isFalse);
      expect(await ApiService().deleteClinic('cln-101'), isFalse);
      expect(await ApiService().deleteProblemRequest('req-101'), isFalse);
      final refFail = await ApiService().deletePatientReferral('ref-101');
      expect(refFail['success'], isFalse);

      expect(requests, contains('DELETE /api/v1/dentists/doc-101'));
      expect(requests, contains('DELETE /api/v1/clinics/cln-101'));
      expect(requests, contains('DELETE /api/v1/admin/problem-requests/req-101'));
      expect(requests, contains('DELETE /api/v1/referrals/ref-101'));

      // Also verify thrown network exception returns false (never false success)
      ApiService.debugHttpClient = MockClient((_) async => throw Exception('Network unreachable'));
      expect(await ApiService().deleteDoctor('doc-101'), isFalse);
      expect(await ApiService().deleteClinic('cln-101'), isFalse);
      expect(await ApiService().deleteProblemRequest('req-101'), isFalse);
      expect((await ApiService().deletePatientReferral('ref-101'))['success'], isFalse);

      // Verify HTTP 200 succeeds truthfully
      ApiService.debugHttpClient = MockClient((_) async => http.Response(jsonEncode({'success': true, 'deleted': true}), 200));
      expect(await ApiService().deleteDoctor('doc-101'), isTrue);
      expect(await ApiService().deleteClinic('cln-101'), isTrue);
      expect(await ApiService().deleteProblemRequest('req-101'), isTrue);
      expect((await ApiService().deletePatientReferral('ref-101'))['success'], isTrue);
    });

    test('2. deleteCurrentPatientAccount preserves local state on Express failure and wipes ONLY after server confirms 200', () async {
      final service = PatientProblemService();
      const patId = '44444444-4444-4444-8444-444444444444';
      final profile = PatientProfile(
        id: patId,
        name: 'Anu Patient',
        email: 'anu@gshealth.test',
        phone: '+919999999999',
      );
      service.updatePatientProfile(
        id: patId,
        name: 'Anu Patient',
        email: 'anu@gshealth.test',
        phone: '+919999999999',
        age: '29',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '+919888888888',
      );
      service.addTestPatient(profile);
      ApiService().setAuthToken('express_patient_jwt');

      // A. Express offline / 503 -> must fail truthfully and keep local patient intact
      ApiService.debugHttpClient = MockClient((req) async {
        expect(req.method, equals('DELETE'));
        expect(req.url.path, endsWith('/auth/delete-account'));
        return http.Response(jsonEncode({'success': false, 'message': 'Backend unavailable'}), 503);
      });

      final failedRes = await service.deleteCurrentPatientAccount();
      expect(failedRes['success'], isFalse);
      expect(service.currentPatient.id, equals(patId));
      expect(service.currentPatient.name, equals('Anu Patient'));
      expect(service.allPatients.any((p) => p.id == patId), isTrue);

      // B. Express confirms 200 -> succeeds and wipes local state
      ApiService.debugHttpClient = MockClient((req) async {
        return http.Response(jsonEncode({'success': true, 'message': 'Account deleted'}), 200);
      });

      final okRes = await service.deleteCurrentPatientAccount();
      expect(okRes['success'], isTrue);
      expect(service.allPatients.any((p) => p.id == patId), isFalse);
      expect(service.currentPatient.id, isEmpty);
    });

    test('3. deleteCurrentDoctorAccount preserves local doctor state on Express failure and wipes ONLY after server confirms 200', () async {
      final service = PatientProblemService();
      final doc = DoctorModel(
        id: 'doc-keep-1',
        userId: 'usr-doc-keep-1',
        name: 'Dr. Keep Me',
        specialty: 'Cardiology',
        qualification: 'MD',
        experienceYears: 7,
        rating: 4.8,
        reviewCount: 5,
        clinicName: 'Sunrise Clinic',
        phone: '+919111111111',
        email: 'doc@gshealth.test',
        status: 'Available',
        nextAvailableSlots: const ['10:00 AM'],
        consultationFee: '₹500',
      );
      service.currentDoctor = doc;
      service.addTestDoctor(doc);
      ApiService().setAuthToken('express_doctor_jwt');

      // A. Express fails -> local doctor & directory list preserved
      ApiService.debugHttpClient = MockClient((_) async => throw Exception('Connection refused'));
      final failRes = await service.deleteCurrentDoctorAccount();
      expect(failRes['success'], isFalse);
      expect(service.currentDoctor?.id, equals('doc-keep-1'));
      expect(service.allDoctors.any((d) => d.id == 'doc-keep-1'), isTrue);

      // B. Express confirms 200 -> succeeds and clears local state
      ApiService.debugHttpClient = MockClient((_) async => http.Response(jsonEncode({'success': true}), 200));
      final okRes = await service.deleteCurrentDoctorAccount();
      expect(okRes['success'], isTrue);
      expect(service.currentDoctor, isNull);
      expect(service.allDoctors.any((d) => d.id == 'doc-keep-1'), isFalse);
    });

    test('4. deleteCurrentClinicAccount preserves local clinic state on Express failure and wipes ONLY after server confirms 200', () async {
      final service = PatientProblemService();
      final clinic = ClinicModel(
        id: 'cln-keep-1',
        clinicName: 'Sunrise Health Center',
        location: 'Hyderabad',
        phone: '+919222222222',
        email: 'clinic@gshealth.test',
      );
      service.addTestClinic(clinic);
      ApiService().setAuthToken('express_clinic_jwt');

      // A. Express returns 500 -> local clinic preserved
      ApiService.debugHttpClient = MockClient((_) async => http.Response(jsonEncode({'success': false, 'message': 'DB error'}), 500));
      final failRes = await service.deleteCurrentClinicAccount(
        clinicId: 'cln-keep-1',
        clinicName: 'Sunrise Health Center',
      );
      expect(failRes['success'], isFalse);
      expect(service.allClinics.any((c) => c.id == 'cln-keep-1'), isTrue);

      // B. Express returns 200 -> succeeds and removes clinic from local state
      ApiService.debugHttpClient = MockClient((_) async => http.Response(jsonEncode({'success': true}), 200));
      final okRes = await service.deleteCurrentClinicAccount(
        clinicId: 'cln-keep-1',
        clinicName: 'Sunrise Health Center',
      );
      expect(okRes['success'], isTrue);
      expect(service.allClinics.any((c) => c.id == 'cln-keep-1'), isFalse);
    });
  });
}
