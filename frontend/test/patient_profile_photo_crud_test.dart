import 'dart:convert';
import 'dart:typed_data';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/theme/app_theme.dart';
import 'package:dentaguru/features/patient/presentation/screens/patient_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Uint8List valid1x1Png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
    PatientDashboardScreen.debugPickProfileImageOverride = null;
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugFetchAppointmentsOverride = ({String? patientId, String? dentistId}) async => [];
    ApiService.debugFetchNotificationsOverride = ({String? role, String? userId}) async => [];
    ApiService.debugFetchDoctorLanguagesOverride = ({bool includeUnavailable = false}) async => ['English'];
    ApiService.debugFetchDentistsOverride = ({
      String? state,
      String? city,
      String? pincode,
      String? specialty,
      String? search,
      String? language,
      List<String>? languages,
      String? availability,
      bool includeUnavailable = false,
    }) async =>
        <dynamic>[];
  });

  tearDown(() async {
    PatientDashboardScreen.debugPickProfileImageOverride = null;
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugFetchAppointmentsOverride = null;
    ApiService.debugFetchNotificationsOverride = null;
    ApiService.debugFetchDoctorLanguagesOverride = null;
    ApiService.debugFetchDentistsOverride = null;
    await SessionService().clearSession();
    await PatientProblemService().clearAllData();
  });

  Future<void> pumpFrames(WidgetTester tester, {int count = 5, int ms = 200}) async {
    for (int i = 0; i < count; i++) {
      await tester.pump(Duration(milliseconds: ms));
    }
  }

  testWidgets('Patient can upload, modify, and remove profile photo from Profile tab and Edit Profile sheet', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const uid = 'pat-photo-crud-1';
    await SessionService().saveSession(
      token: 'jwt-photo-crud',
      role: 'Patient',
      userId: uid,
      name: 'Anu',
      phone: '9063663180',
      email: 'anu@example.com',
    );
    final svc = PatientProblemService();
    svc.updatePatientProfile(
      id: uid,
      name: 'Anu',
      email: 'anu@example.com',
      phone: '9063663180',
      age: '27',
      gender: 'Female',
      bloodGroup: 'O+',
      emergencyContact: '9063663180',
      city: 'Warangal',
      pincode: '506001',
      syncRemote: false,
    );

    final payloads = <Map<String, dynamic>>[];
    ApiService.debugUpdatePatientProfileOverride = ({
      required String patientId,
      String? pincode,
      String? age,
      String? gender,
      String? profilePhoto,
      String? name,
      String? city,
      bool completeProfile = true,
    }) async {
      payloads.add(Map<String, dynamic>.from(ApiService.debugLastUpdatePatientProfilePayload ?? {}));
      final removing = ApiService.debugLastUpdatePatientProfilePayload?['removeProfilePhoto'] == true;
      return {
        'success': true,
        'user': {
          'id': patientId,
          'name': name ?? 'Anu',
          'city': city ?? 'Warangal',
          'pincode': pincode ?? '506001',
          'age': age ?? '27',
          'gender': gender ?? 'Female',
          'profilePhoto': removing ? null : 'https://wskeaqayzyyuvuupeiis.supabase.co/storage/v1/object/public/dentaguru-storage/avatars/$patientId/test.png',
        },
      };
    };
    PatientDashboardScreen.debugPickProfileImageOverride = () async => valid1x1Png;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: const PatientDashboardScreen(),
        ),
      ),
    );
    await pumpFrames(tester);

    // Open Profile tab via header avatar button
    await tester.tap(find.byKey(const Key('dashboard_profile_avatar_button')));
    await pumpFrames(tester);
    expect(find.byKey(const Key('profile_avatar_edit_button')), findsOneWidget);
    expect(find.byKey(const Key('profile_avatar_camera_badge')), findsOneWidget);

    // 1. Upload photo via camera badge bottom sheet
    await tester.tap(find.byKey(const Key('profile_avatar_camera_badge')));
    await pumpFrames(tester);
    expect(find.text('Upload Photo from Gallery'), findsOneWidget);
    await tester.tap(find.byKey(const Key('profile_photo_option_gallery')));
    await pumpFrames(tester);
    expect(payloads.length, 1);
    expect(svc.currentPatient.photoBytes, isNotNull);

    // 2. Open Edit Profile sheet -> shows Change & Remove buttons
    await tester.tap(find.byKey(const Key('edit_profile_button')));
    await pumpFrames(tester);
    expect(find.byKey(const Key('edit_profile_change_photo_button')), findsOneWidget);
    expect(find.byKey(const Key('edit_profile_remove_photo_button')), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);

    // 3. Remove photo inside Edit Profile sheet & Save Changes
    await tester.tap(find.byKey(const Key('edit_profile_remove_photo_button')));
    await pumpFrames(tester);
    expect(find.text('Upload'), findsOneWidget);
    expect(find.byKey(const Key('edit_profile_remove_photo_button')), findsNothing);

    final saveBtn = find.byKey(const Key('save_profile_changes_button'));
    await tester.ensureVisible(saveBtn);
    await tester.tap(saveBtn);
    await pumpFrames(tester);

    expect(payloads.length, 2);
    expect(payloads.last['removeProfilePhoto'], isTrue);
    expect(svc.currentPatient.photoBytes, isNull);
    expect(svc.currentPatient.profileImageUrl, isNull);
  });
}
