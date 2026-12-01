import 'dart:async';
import 'dart:convert';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final doc1 = DoctorModel(
    id: 'doc-iso-1',
    userId: 'doc-user-1',
    name: 'Dr. Ananya Rao',
    specialty: 'Cardiology',
    qualification: 'MD Cardiology',
    experienceYears: 12,
    rating: 4.9,
    reviewCount: 40,
    clinicName: 'GS Heart Clinic',
    phone: '9000010001',
    email: 'ananya@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹600',
  );

  final doc2 = DoctorModel(
    id: 'doc-iso-2',
    userId: 'doc-user-2',
    name: 'Dr. Vikram Sen',
    specialty: 'Orthodontics',
    qualification: 'MDS',
    experienceYears: 9,
    rating: 4.7,
    reviewCount: 25,
    clinicName: 'GS Smile Studio',
    phone: '9000010002',
    email: 'vikram@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹500',
  );

  final doc3 = DoctorModel(
    id: 'doc-iso-3',
    userId: 'doc-user-3',
    name: 'Dr. Kavitha Nair',
    specialty: 'Dermatology',
    qualification: 'MD Dermatology',
    experienceYears: 15,
    rating: 4.8,
    reviewCount: 60,
    clinicName: 'GS Skin Care',
    phone: '9000010003',
    email: 'kavitha@gshealth.test',
    status: 'Available',
    nextAvailableSlots: const ['02:00 PM'],
    consultationFee: '₹700',
  );

  late Map<String, Set<String>> mockRemoteDb;
  late PatientProblemService service;

  setUp(() async {
    // Seed a legacy poisoned global 'dentaguru_my_doctor_ids' key to verify it is purged and NEVER leaked
    SharedPreferences.setMockInitialValues({
      'dentaguru_my_doctor_ids': jsonEncode(['doc-iso-1', 'doc-iso-2', 'doc-iso-3']),
    });

    mockRemoteDb = {
      'pat-account-A': <String>{},
      'pat-account-B': <String>{},
    };

    ApiService.debugFetchMyDoctorsOverride = ({required String patientId}) async {
      return List<String>.from(mockRemoteDb[patientId] ?? const <String>[]);
    };
    ApiService.debugAddMyDoctorOverride = ({required String patientId, required String doctorId}) async {
      mockRemoteDb.putIfAbsent(patientId, () => <String>{}).add(doctorId);
      return true;
    };
    ApiService.debugRemoveMyDoctorOverride = ({required String patientId, required String doctorId}) async {
      mockRemoteDb[patientId]?.remove(doctorId);
      return true;
    };

    service = PatientProblemService();
    await service.clearPatientSessionCache();
    service.setDoctorsForTesting([doc1, doc2, doc3]);
  });

  tearDown(() async {
    ApiService.debugFetchMyDoctorsOverride = null;
    ApiService.debugAddMyDoctorOverride = null;
    ApiService.debugRemoveMyDoctorOverride = null;
    await service.clearPatientSessionCache();
  });

  group('Favourite Doctors — Per-Patient State, Storage & Session Switch Isolation', () {
    test('Two distinct patient accounts maintain completely independent favourite lists across add, remove, logout, login, and poisoned legacy global cache', () async {
      // 1. Login as Patient A
      service.updatePatientProfile(
        id: 'pat-account-A',
        name: 'Aarav Patel',
        email: 'aarav@gshealth.test',
        phone: '9888811111',
        age: '31',
        gender: 'Male',
        bloodGroup: 'O+',
        emergencyContact: '9888811111',
        syncRemote: false,
      );
      await service.syncMyDoctorsFromApi();
      expect(service.myDoctors, isEmpty);

      // Patient A adds Doctor 1 and Doctor 2
      await service.addDoctorToMyDoctors(doc1);
      await service.addDoctorToMyDoctors(doc2);
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-1', 'doc-iso-2'}));
      expect(mockRemoteDb['pat-account-A'], equals({'doc-iso-1', 'doc-iso-2'}));

      // Verify legacy global key was purged and NEVER written
      final prefsAfterA = await SharedPreferences.getInstance();
      expect(prefsAfterA.getString('dentaguru_my_doctor_ids'), isNull);
      expect(prefsAfterA.getString('dentaguru_my_doctor_ids_pat-account-A'), isNotNull);

      // 2. Patient A logs out -> in-memory favourites MUST be cleared immediately
      await service.clearPatientSessionCache();
      expect(service.myDoctors, isEmpty);
      expect(service.myDoctorIds, isEmpty);

      // 3. Login as Patient B (who has ZERO favourites) -> MUST NOT see Patient A's doctors
      service.updatePatientProfile(
        id: 'pat-account-B',
        name: 'Meera Iyer',
        email: 'meera@gshealth.test',
        phone: '9888822222',
        age: '28',
        gender: 'Female',
        bloodGroup: 'A+',
        emergencyContact: '9888822222',
        syncRemote: false,
      );
      await service.syncMyDoctorsFromApi();
      expect(service.myDoctors, isEmpty);
      expect(service.isDoctorAdded(doc1.id), isFalse);
      expect(service.isDoctorAdded(doc2.id), isFalse);

      // Patient B adds Doctor 2 and Doctor 3
      await service.addDoctorToMyDoctors(doc2);
      await service.addDoctorToMyDoctors(doc3);
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-2', 'doc-iso-3'}));
      expect(mockRemoteDb['pat-account-B'], equals({'doc-iso-2', 'doc-iso-3'}));

      // 4. Switch directly back to Patient A -> sees ONLY Patient A's doctors (doc1 & doc2, NOT doc3)
      await service.clearPatientSessionCache();
      service.updatePatientProfile(
        id: 'pat-account-A',
        name: 'Aarav Patel',
        email: 'aarav@gshealth.test',
        phone: '9888811111',
        age: '31',
        gender: 'Male',
        bloodGroup: 'O+',
        emergencyContact: '9888811111',
        syncRemote: false,
      );
      await service.syncMyDoctorsFromApi();
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-1', 'doc-iso-2'}));
      expect(service.isDoctorAdded(doc3.id), isFalse);

      // 5. Patient A removes Doctor 2 -> removed ONLY for Patient A; Patient B still retains Doctor 2 & Doctor 3
      await service.removeDoctorFromMyDoctors(doc2);
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-1'}));
      expect(mockRemoteDb['pat-account-A'], equals({'doc-iso-1'}));
      expect(mockRemoteDb['pat-account-B'], equals({'doc-iso-2', 'doc-iso-3'}));

      // Verify Patient B still sees Doctor 2 & Doctor 3 after re-login
      await service.clearPatientSessionCache();
      service.updatePatientProfile(
        id: 'pat-account-B',
        name: 'Meera Iyer',
        email: 'meera@gshealth.test',
        phone: '9888822222',
        age: '28',
        gender: 'Female',
        bloodGroup: 'A+',
        emergencyContact: '9888822222',
        syncRemote: false,
      );
      await service.syncMyDoctorsFromApi();
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-2', 'doc-iso-3'}));
    });

    test('Stale in-flight syncMyDoctorsFromApi response for Patient A never overwrites Patient B after fast account switch', () async {
      final completerA = Completer<List<String>?>();

      ApiService.debugFetchMyDoctorsOverride = ({required String patientId}) {
        if (patientId == 'pat-account-A') return completerA.future;
        return Future.value(['doc-iso-3']);
      };

      // Login Patient A and start slow sync
      service.updatePatientProfile(
        id: 'pat-account-A',
        name: 'Aarav Patel',
        email: 'aarav@gshealth.test',
        phone: '9888811111',
        age: '31',
        gender: 'Male',
        bloodGroup: 'O+',
        emergencyContact: '9888811111',
        syncRemote: false,
      );
      final futureA = service.syncMyDoctorsFromApi();

      // Switch immediately to Patient B before Patient A's request returns
      service.updatePatientProfile(
        id: 'pat-account-B',
        name: 'Meera Iyer',
        email: 'meera@gshealth.test',
        phone: '9888822222',
        age: '28',
        gender: 'Female',
        bloodGroup: 'A+',
        emergencyContact: '9888822222',
        syncRemote: false,
      );
      await service.syncMyDoctorsFromApi();
      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-3'}));

      // Now Patient A's stale request finishes with doc1 & doc2 -> MUST be ignored!
      completerA.complete(['doc-iso-1', 'doc-iso-2']);
      await futureA;

      expect(service.myDoctors.map((d) => d.id).toSet(), equals({'doc-iso-3'}));
      expect(service.isDoctorAdded(doc1.id), isFalse);
      expect(service.isDoctorAdded(doc2.id), isFalse);
    });
  });
}
