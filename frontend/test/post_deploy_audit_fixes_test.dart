import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dentaguru/core/models/user_session.dart';
import 'package:dentaguru/core/routes/app_router.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/app_badge_service.dart';
import 'package:dentaguru/core/services/firebase_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/core/utils/clinic_directions_helper.dart';
import 'package:dentaguru/core/widgets/verification_status_banner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugFetchRealtimeTokenOverride = null;
    FirebaseService.debugNavigateOverride = null;
    FirebaseService.resetNotificationTapDeduplicationForTesting();
  });

  tearDown(() {
    ApiService.debugUpdatePatientProfileOverride = null;
    ApiService.debugFetchRealtimeTokenOverride = null;
    FirebaseService.debugNavigateOverride = null;
    FirebaseService.resetNotificationTapDeduplicationForTesting();
  });

  test('C-2: persistPatientProfile does not fabricate O Positive (O+) blood group when unset', () async {
    final service = PatientProblemService();
    service.currentPatient = PatientProfile(
      id: '11111111-1111-4111-8111-111111111111',
      name: 'Ravi Kumar',
      phone: '9876543210',
      bloodGroup: '',
    );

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
      return {
        'success': true,
        'user': {
          'id': patientId,
          'name': name ?? 'Ravi Kumar',
          'bloodGroup': '',
        },
      };
    };

    final res = await service.persistPatientProfile(
      id: '11111111-1111-4111-8111-111111111111',
      name: 'Ravi Kumar',
      phone: '9876543210',
      email: 'ravi@example.com',
      age: '29',
      gender: 'Male',
      bloodGroup: '',
      emergencyContact: '',
      city: 'Hyderabad',
      pincode: '500032',
    );

    expect(res['success'], isTrue);
    expect(ApiService.debugLastUpdatePatientProfilePayload?['bloodGroup'], '');
    expect(service.currentPatient.bloodGroup, isNot(contains('O Positive')));
  });

  test('H-1: FirebaseService.handleNotificationPayload deduplicates rapid duplicate dispatches', () {
    final routes = <String>[];
    FirebaseService.debugNavigateOverride = (route) => routes.add(route);

    final payload = {
      'notificationId': 'notif-123',
      'type': 'referral_accepted',
      'referralId': 'ref-999',
    };

    FirebaseService.handleNotificationPayload(
      payload,
      source: 'background_tap',
      userRoleOverride: 'Doctor',
    );
    FirebaseService.handleNotificationPayload(
      payload,
      source: 'native_badge_tap',
      userRoleOverride: 'Doctor',
    );

    expect(routes.length, 1);
    expect(routes.first, contains('/dentist'));
    expect(routes.first, contains('openSection=sent_referrals'));
  });

  test('H-3 & H-15: clinic_manager role normalized across badge & notification routing', () {
    expect(AppBadgeService.normalizeRole('clinic_manager'), 'clinic');
    expect(AppBadgeService.normalizeRole('CLINIC_MANAGER'), 'clinic');

    final route = FirebaseService.resolveRouteFromNotificationData(
      {'type': 'open_notifications', 'openNotifications': 'true'},
      userRole: 'clinic_manager',
    );
    expect(route, startsWith('/clinic'));
    expect(route, contains('openSection=notifications'));
  });

  test('H-10: ClinicDirectionsHelper ignores numeric OSM and photon place IDs', () {
    final osmNumericUri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
      latitude: 17.385044,
      longitude: 78.486671,
      placeId: '281947123',
      clinicName: 'City Dental',
    );
    expect(osmNumericUri, isNotNull);
    expect(osmNumericUri!.queryParameters['query'], '17.385044,78.486671');
    expect(osmNumericUri.queryParameters.containsKey('query_place_id'), isFalse);

    final osmPrefixedUri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
      latitude: 17.385044,
      longitude: 78.486671,
      placeId: 'osm:281947123',
      clinicName: 'City Dental',
    );
    expect(osmPrefixedUri!.queryParameters.containsKey('query_place_id'), isFalse);

    final googlePlaceUri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
      latitude: 17.385044,
      longitude: 78.486671,
      placeId: 'ChIJx9Lr6tqZyzsRw4R1J0example',
      clinicName: 'City Dental',
    );
    expect(googlePlaceUri!.queryParameters['query_place_id'], 'ChIJx9Lr6tqZyzsRw4R1J0example');
  });

  test('H-11: SessionService.bindRealtimeSession skips /auth/realtime-token for Sub-Admin', () async {
    int realtimeTokenCalls = 0;
    ApiService.debugFetchRealtimeTokenOverride = () async {
      realtimeTokenCalls++;
      return {'success': true, 'realtimeToken': 'should-not-be-called'};
    };

    final subAdminSession = UserSession(
      token: 'jwt-sub-admin',
      role: 'Sub-Admin',
      userId: 'sub-1',
      email: 'coord@example.com',
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(days: 7)),
    );

    final bound = await SessionService().bindRealtimeSession(subAdminSession);
    expect(bound, isFalse);
    expect(realtimeTokenCalls, 0);
  });

  test('H-15: evaluateRouteRedirect restricts Sub-Admin from /patient, /dentist, /clinic & allows clinic_manager on /clinic', () {
    final subAdmin = UserSession(
      token: 'jwt-sub',
      role: 'Sub-Admin',
      userId: 'sub-1',
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(days: 7)),
    );

    expect(evaluateRouteRedirect(path: '/patient', session: subAdmin), '/sub-admin');
    expect(evaluateRouteRedirect(path: '/dentist', session: subAdmin), '/sub-admin');
    expect(evaluateRouteRedirect(path: '/clinic', session: subAdmin), '/sub-admin');
    expect(evaluateRouteRedirect(path: '/sub-admin', session: subAdmin), isNull);
    expect(evaluateRouteRedirect(path: '/admin/referrals', session: subAdmin), isNull);

    final clinicMgr = UserSession(
      token: 'jwt-cm',
      role: 'clinic_manager',
      userId: 'cm-1',
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(days: 7)),
    );
    expect(evaluateRouteRedirect(path: '/clinic', session: clinicMgr), isNull);
    expect(evaluateRouteRedirect(path: '/clinic/profile', session: clinicMgr), isNull);
  });

  testWidgets('M-8: VerificationStatusBanner treats legacy VERIFIED status as APPROVED (hidden)', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VerificationStatusBanner(
            initialStatus: 'VERIFIED',
            entityType: 'doctor',
            entityId: 'doc-1',
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Verification'), findsNothing);
  });
}
