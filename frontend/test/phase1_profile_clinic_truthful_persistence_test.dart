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
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugUpdateDoctorProfileOverride = null;
    ApiService.debugUpdateClinicProfileOverride = null;
    ApiService.debugAssociateClinicDoctorOverride = null;
    ApiService.debugRemoveDoctorFromClinicOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugRegisterOverride = null;

    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().clearSession();
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugUpdateDoctorProfileOverride = null;
    ApiService.debugUpdateClinicProfileOverride = null;
    ApiService.debugAssociateClinicDoctorOverride = null;
    ApiService.debugRemoveDoctorFromClinicOverride = null;
    ApiService.debugFetchClinicsOverride = null;
    ApiService.debugRegisterOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  group('Phase 1 Profile & Clinic Truthful Persistence', () {
    test('persistPatientProfile does NOT mutate local profile or SessionService on backend 500/400', () async {
      await SessionService().saveSession(
        userId: 'pat-1',
        name: 'Original Patient',
        email: 'orig@gshealth.test',
        phone: '9000011111',
        role: 'Patient',
        token: 'tok-pat-1',
      );
      service.updatePatientProfile(
        id: 'pat-1',
        name: 'Original Patient',
        email: 'orig@gshealth.test',
        phone: '9000011111',
        age: '28',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9000011111',
        city: 'Hyderabad',
        state: 'Telangana',
        pincode: '500001',
        syncRemote: false,
      );

      Map<String, dynamic>? sentBody;
      ApiService.debugHttpClient = MockClient((req) async {
        sentBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'success': false, 'message': 'Database write failed'}),
          500,
        );
      });

      final failRes = await service.persistPatientProfile(
        id: 'pat-1',
        name: 'Mutated Name Should Not Stick',
        email: 'orig@gshealth.test',
        phone: '9000011111',
        age: '30',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9000011111',
        city: 'Warangal',
        state: 'Telangana',
        district: 'Warangal',
        districtId: 'dist-warangal',
        pincode: '506001',
      );

      expect(failRes['success'], isFalse);
      expect(sentBody?['state'], equals('Telangana'));
      expect(sentBody?['district'], equals('Warangal'));
      expect(sentBody?['districtId'], equals('dist-warangal'));
      // Local state and session remain untouched on failure
      expect(service.currentPatient.name, equals('Original Patient'));
      expect(service.currentPatient.city, equals('Hyderabad'));
      expect(SessionService().currentSession?.name, equals('Original Patient'));

      // Now simulate confirmed backend 200 response
      ApiService.debugHttpClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Patient profile saved successfully.',
            'user': {
              'id': 'pat-1',
              'name': 'Confirmed Name',
              'city': 'Warangal',
              'state': 'Telangana',
              'district': 'Warangal',
              'districtId': 'dist-warangal',
              'pincode': '506001',
            },
          }),
          200,
        );
      });

      final okRes = await service.persistPatientProfile(
        id: 'pat-1',
        name: 'Confirmed Name',
        email: 'orig@gshealth.test',
        phone: '9000011111',
        age: '30',
        gender: 'Female',
        bloodGroup: 'O+',
        emergencyContact: '9000011111',
        city: 'Warangal',
        state: 'Telangana',
        district: 'Warangal',
        districtId: 'dist-warangal',
        pincode: '506001',
      );

      expect(okRes['success'], isTrue);
      expect(service.currentPatient.name, equals('Confirmed Name'));
      expect(service.currentPatient.city, equals('Warangal'));
      expect(SessionService().currentSession?.name, equals('Confirmed Name'));
    });

    test('updateDoctorProfessionalProfile returns failure & preserves doctor state on non-image 422/500 errors', () async {
      service.registerDoctor(
        id: 'doc-1',
        userId: 'doc-user-1',
        name: 'Dr. Original',
        email: 'doc@gshealth.test',
        phone: '9888811111',
        licenseNumber: 'MED-001',
        specialty: 'Dentistry',
        clinicName: 'Original Clinic',
        experienceYears: 5,
        languages: const ['English'],
        setAsCurrentDoctor: true,
        skipApiRegister: true,
      );

      ApiService.debugUpdateDoctorProfileOverride = (doctorId, payload) async => {
            'success': false,
            'code': 'LINKED_USER_NOT_FOUND',
            'message': 'Doctor profile is not linked to a valid user account.',
          };

      final res = await service.updateDoctorProfessionalProfile(
        doctorId: 'doc-1',
        languages: const ['English', 'Hindi'],
      );

      expect(res['success'], isFalse);
      expect(res['code'], equals('LINKED_USER_NOT_FOUND'));
      expect(service.currentDoctor?.languages, equals(const ['English']));
    });

    test('updateClinicDetails rejects 400 validation errors & LOCAL- IDs without mutating clinics cache', () async {
      ApiService.debugFetchClinicsOverride = () async => [
            {
              'id': 'clinic-real-1',
              'clinicName': 'Original Clinic',
              'location': 'Old Road, Hyderabad',
              'city': 'Hyderabad',
              'state': 'Telangana',
              'pincode': '500001',
            },
          ];
      await service.syncClinicsFromApi();

      ApiService.debugHttpClient = MockClient((req) async {
        return http.Response(
          jsonEncode({'success': false, 'message': 'Please enter a valid 6-digit pincode.'}),
          400,
        );
      });

      final badRes = await service.updateClinicDetails(
        clinicId: 'clinic-real-1',
        clinicName: 'Renamed Clinic',
        location: 'New Road',
        pincode: '12',
      );

      expect(badRes['success'], isFalse);
      expect(badRes['message'], contains('6-digit pincode'));
      expect(service.allClinics.first.clinicName, equals('Original Clinic'));
      expect(service.allClinics.first.pincode, equals('500001'));

      final localRes = await service.updateClinicDetails(
        clinicId: 'LOCAL-123',
        clinicName: 'Phantom Clinic',
        location: 'Nowhere',
      );
      expect(localRes['success'], isFalse);
    });

    test('associateDoctorWithClinicWithResult & removeDoctorFromClinicWithResult pass real clinicId and never fake success', () async {
      ApiService.debugFetchClinicsOverride = () async => [
            {
              'id': 'clinic-real-1',
              'clinicName': 'Sunrise Clinic',
              'location': 'Hyderabad',
            },
          ];
      await service.syncClinicsFromApi();
      service.registerDoctor(
        id: 'doc-assoc-1',
        userId: 'doc-assoc-user-1',
        name: 'Dr. Link Test',
        email: 'link@gshealth.test',
        phone: '9777711111',
        licenseNumber: 'MED-002',
        specialty: 'Cardiology',
        clinicName: 'Independent Practice',
        experienceYears: 6,
        skipApiRegister: true,
      );

      String? capturedAssocClinicId;
      ApiService.debugAssociateClinicDoctorOverride = ({
        required String clinicId,
        required String doctorId,
        required String clinicName,
      }) async {
        capturedAssocClinicId = clinicId;
        return {'success': false, 'code': 'FORBIDDEN', 'message': 'Not clinic owner'};
      };

      final failAssoc = await service.associateDoctorWithClinicWithResult(
        doctorId: 'doc-assoc-1',
        clinicName: 'Sunrise Clinic',
      );
      expect(capturedAssocClinicId, equals('clinic-real-1'));
      expect(failAssoc['success'], isFalse);
      expect(service.allDoctors.first.clinicName, equals('Independent Practice'));

      ApiService.debugAssociateClinicDoctorOverride = ({
        required String clinicId,
        required String doctorId,
        required String clinicName,
      }) async =>
          {'success': true, 'message': 'Associated'};

      final okAssoc = await service.associateDoctorWithClinicWithResult(
        doctorId: 'doc-assoc-1',
        clinicName: 'Sunrise Clinic',
      );
      expect(okAssoc['success'], isTrue);
      expect(service.allDoctors.first.clinicName, equals('Sunrise Clinic'));
      expect(service.allDoctors.first.clinicId, equals('clinic-real-1'));

      // Removal failure preserves clinic association
      ApiService.debugRemoveDoctorFromClinicOverride = ({
        required String clinicId,
        required String doctorId,
      }) async =>
          {'success': false, 'message': 'Server error'};

      final failRemove = await service.removeDoctorFromClinicWithResult(
        doctorId: 'doc-assoc-1',
        clinicName: 'Sunrise Clinic',
      );
      expect(failRemove['success'], isFalse);
      expect(service.allDoctors.first.clinicName, equals('Sunrise Clinic'));
    });

    test('registerDoctorWithPersistence aborts cleanly without adding phantom doctor on API failure', () async {
      ApiService.debugRegisterOverride = ({
        required String name,
        required String phone,
        String? email,
        String? password,
        String role = 'Patient',
        String? age,
        String? gender,
        String? bloodGroup,
        String? emergencyContact,
        String? specialty,
        String? licenseNumber,
        String? clinicId,
        String? clinicName,
        String? clinicAddress,
        String? consultationFee,
        String? bio,
        String? location,
        String? state,
        String? district,
        String? districtId,
        String? city,
        String? pincode,
        String? country,
        String? placeId,
        double? latitude,
        double? longitude,
        String? qualification,
        int? experienceYears,
        String? profilePhoto,
        List<String>? languages,
        String? preferredLanguage,
        String? referralCode,
        List<String>? departmentIds,
        List<String>? departments,
        String? certificateFileBase64,
        String? certificateFileName,
        String? certificateMimeType,
        String? certificateType,
        String? personalPhone,
        String? personalPhoneCountryCode,
        String? clinicPhone,
        String? clinicPhoneCountryCode,
        bool? useSameContactNumber,
      }) async =>
          {'success': false, 'message': 'Phone number already registered.'};

      final res = await service.registerDoctorWithPersistence(
        name: 'Phantom Doc',
        email: 'phantom@gshealth.test',
        phone: '9666611111',
        specialty: 'Dentistry',
      );

      expect(res['success'], isFalse);
      expect(res['message'], contains('already registered'));
      expect(service.allDoctors, isEmpty);
    });
  });
}
