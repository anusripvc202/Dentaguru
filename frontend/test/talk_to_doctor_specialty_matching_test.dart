import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/problem_specialty_matcher.dart';
import 'package:dentaguru/features/patient/presentation/screens/talk_to_dentist_now_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

DoctorModel _doc({
  required String id,
  required String name,
  required String specialty,
  String verificationStatus = 'VERIFIED',
  String accountStatus = 'ACTIVE',
  String status = 'Available',
  bool onlineEnabled = true,
  List<String> languages = const ['English', 'Telugu'],
}) {
  return DoctorModel(
    id: id,
    userId: 'u-$id',
    name: name,
    specialty: specialty,
    qualification: 'MBBS, MD',
    clinicId: 'c-$id',
    clinicName: '$name Clinic',
    phone: '9876543210',
    email: '$id@example.com',
    status: status,
    onlineStatus: status == 'Available' ? 'Online' : 'Offline',
    verificationStatus: verificationStatus,
    accountStatus: accountStatus,
    onlineConsultationEnabled: onlineEnabled,
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
    rating: 4.8,
    reviewCount: 20,
    experienceYears: 8,
    languages: languages,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late PatientProblemService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    service = PatientProblemService();
    await service.clearAllData();
    service.currentPatient = PatientProfile(
      id: 'pat-match-1',
      name: 'Test Patient',
      phone: '9876543210',
      city: 'Hyderabad',
      languages: const ['English', 'Telugu'],
    );
  });

  tearDown(() async {
    ApiService.debugCreateProblemRequestOverride = null;
    await service.clearAllData();
  });

  group('ProblemSpecialtyMatcher unit tests', () {
    final dermDoc = _doc(id: 'd-derm', name: 'Dr. Derm', specialty: 'Dermatology');
    final cardioDoc = _doc(id: 'd-cardio', name: 'Dr. Cardio', specialty: 'Cardiology');
    final dentalDoc = _doc(id: 'd-dental', name: 'Dr. Dental', specialty: 'Dentistry');
    final genMedDoc = _doc(id: 'd-gen', name: 'Dr. Gen', specialty: 'General Physician / MBBS');
    final unverifiedDerm = _doc(
      id: 'd-derm-pending',
      name: 'Dr. Pending',
      specialty: 'Dermatology',
      verificationStatus: 'PENDING_VERIFICATION',
    );
    final offlineOnlyCardio = _doc(
      id: 'd-cardio-offline',
      name: 'Dr. OfflineOnly',
      specialty: 'Cardiology',
      status: 'Offline',
      onlineEnabled: false,
    );

    test('1. Skin problem matches ONLY eligible Dermatology doctors', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [dermDoc, unverifiedDerm, cardioDoc, dentalDoc, genMedDoc],
        problemText: 'Skin allergy, itching, rashes',
      );
      expect(res.classification.specialty, 'Dermatology');
      expect(res.isGeneralMedicineFallback, isFalse);
      expect(res.matchedDoctors.map((d) => d.id), ['d-derm']);
    });

    test('2. Heart-related problem matches ONLY eligible Cardiology doctors', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [dermDoc, cardioDoc, offlineOnlyCardio, dentalDoc, genMedDoc],
        problemText: 'Heart palpitations and high blood pressure',
      );
      expect(res.classification.specialty, 'Cardiology');
      expect(res.isGeneralMedicineFallback, isFalse);
      expect(res.matchedDoctors.map((d) => d.id), ['d-cardio']);
    });

    test('3. Dental problem matches ONLY Dentistry doctors', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [dermDoc, cardioDoc, dentalDoc, genMedDoc],
        problemText: 'Tooth pain and bleeding gums',
      );
      expect(res.classification.specialty, 'Dentistry');
      expect(res.isGeneralMedicineFallback, isFalse);
      expect(res.matchedDoctors.map((d) => d.id), ['d-dental']);
    });

    test('4. General health problem matches General Medicine doctors', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [dermDoc, cardioDoc, dentalDoc, genMedDoc],
        problemText: 'Fever and weakness',
      );
      expect(res.classification.specialty, 'General Medicine');
      expect(res.matchedDoctors.map((d) => d.id), ['d-gen']);
    });

    test('5. Unavailable target speciality falls back strictly to General Medicine with exact banner', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [unverifiedDerm, cardioDoc, dentalDoc, genMedDoc],
        problemText: 'Skin allergy, itching, rashes',
      );
      expect(res.classification.specialty, 'Dermatology');
      expect(res.isGeneralMedicineFallback, isTrue);
      expect(
        res.fallbackBannerMessage,
        'No available doctors in the selected speciality. Showing General Medicine doctors.',
      );
      expect(res.matchedDoctors.map((d) => d.id), ['d-gen']);
    });

    test('6. Both target speciality and General Medicine unavailable -> empty (never connects unrelated specialist)', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [cardioDoc, dentalDoc],
        problemText: 'Skin allergy, itching, rashes',
      );
      expect(res.isNoDoctorsAvailable, isTrue);
      expect(res.matchedDoctors, isEmpty);
    });

    test('7. Uncertain description safely routes to General Medicine', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [cardioDoc, dentalDoc, genMedDoc],
        problemText: 'Feeling uneasy since yesterday',
      );
      expect(res.classification.isUncertain, isTrue);
      expect(res.classification.specialty, 'General Medicine');
      expect(res.matchedDoctors.map((d) => d.id), ['d-gen']);
    });

    test('8. Emergency symptom sets isEmergency = true', () {
      final res = ProblemSpecialtyMatcher.matchEligibleOnlineDoctors(
        allDoctors: [cardioDoc, genMedDoc],
        problemText: 'Severe chest pain and difficulty breathing',
      );
      expect(res.classification.isEmergency, isTrue);
      expect(res.classification.emergencyWarning, isNotNull);
    });
  });

  group('TalkToDentistNowScreen problem matching widget tests', () {
    Future<void> pumpScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const ProviderScope(child: MaterialApp(home: TalkToDentistNowScreen())),
      );
      await tester.pump();
    }

    testWidgets('Shows exact General Medicine fallback banner when Dermatology unavailable and connects to General Medicine doctor', (tester) async {
      Map<String, dynamic>? capturedPayload;
      ApiService.debugCreateProblemRequestOverride = (payload) async {
        capturedPayload = Map<String, dynamic>.from(payload);
        return {
          'success': true,
          'request': {
            'id': 'pr-fallback-1',
            ...payload,
            'status': 'DENTIST_ASSIGNED',
          },
        };
      };
      service.setDoctorsForTesting([
        _doc(id: 'd-cardio', name: 'Dr. Heart', specialty: 'Cardiology'),
        _doc(id: 'd-gen', name: 'Dr. Primary Care', specialty: 'General Medicine'),
      ]);
      await pumpScreen(tester);

      await tester.enterText(
        find.byKey(const Key('talk_to_dentist_concern_input')),
        'Skin allergy, itching, rashes',
      );
      await tester.pump();

      expect(find.byKey(const Key('talk_to_dentist_fallback_banner')), findsOneWidget);
      expect(
        find.text('No available doctors in the selected speciality. Showing General Medicine doctors.'),
        findsOneWidget,
      );
      expect(find.text('1 doctor online right now'), findsOneWidget);

      await tester.tap(find.byKey(const Key('talk_to_dentist_connect_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.textContaining('Dr. Primary Care'), findsOneWidget);
      expect(capturedPayload?['preferredDoctorId'], 'd-gen');
      expect(capturedPayload?['specialty'], 'General Medicine');
      expect(service.requests.first.preferredDoctorId, 'd-gen');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Emergency symptoms show immediate emergency care dialog instead of silent waiting', (tester) async {
      service.setDoctorsForTesting([
        _doc(id: 'd-cardio', name: 'Dr. Heart', specialty: 'Cardiology'),
      ]);
      await pumpScreen(tester);

      await tester.enterText(
        find.byKey(const Key('talk_to_dentist_concern_input')),
        'Severe chest pain and difficulty breathing',
      );
      await tester.pump();

      expect(find.byKey(const Key('talk_to_dentist_emergency_banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('talk_to_dentist_connect_button')));
      await tester.pump();

      expect(find.byKey(const Key('talk_to_dentist_emergency_dialog')), findsOneWidget);
      expect(find.text('Immediate Emergency Care Recommended'), findsOneWidget);
      expect(service.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Both speciality and General Medicine unavailable shows Retry & never connects unrelated specialist', (tester) async {
      service.setDoctorsForTesting([
        _doc(id: 'd-cardio', name: 'Dr. Heart', specialty: 'Cardiology'),
      ]);
      await pumpScreen(tester);

      await tester.enterText(
        find.byKey(const Key('talk_to_dentist_concern_input')),
        'Skin allergy and rashes',
      );
      await tester.pump();

      expect(find.text('No doctors online right now'), findsOneWidget);

      await tester.tap(find.byKey(const Key('talk_to_dentist_connect_button')));
      await tester.pump();

      expect(find.byKey(const Key('talk_to_dentist_retry_button')), findsOneWidget);
      expect(service.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
