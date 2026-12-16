import 'dart:async';
import 'dart:convert';

import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/services/session_service.dart';
import 'package:dentaguru/features/patient/presentation/screens/find_doctors_screen.dart';
import 'package:dentaguru/features/patient/presentation/screens/refer_a_friend_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late PatientProblemService service;

  final docTarget = DoctorModel(
    id: 'doc-search-1',
    userId: 'u-doc-search-1',
    clinicId: 'cli-search-1',
    name: 'Dr. Kavya Rao',
    specialty: 'Neurology',
    qualification: 'DM Neurology',
    experienceYears: 9,
    rating: 4.9,
    reviewCount: 22,
    clinicName: 'Raghu Hospital',
    clinicAddress: 'Hanumakonda Main Rd',
    city: 'Hanumakonda',
    state: 'Telangana',
    pincode: '506001',
    phone: '',
    email: 'kavya@gshealth.test',
    status: 'Busy – Online Consultation',
    verificationStatus: 'VERIFIED',
    nextAvailableSlots: const ['10:00 AM'],
    consultationFee: '₹500',
  );

  final docOther = DoctorModel(
    id: 'doc-search-2',
    userId: 'u-doc-search-2',
    clinicId: 'cli-search-2',
    name: 'Dr. Arjun Mehta',
    specialty: 'Cardiology',
    qualification: 'DM Cardiology',
    experienceYears: 12,
    rating: 4.8,
    reviewCount: 30,
    clinicName: 'Metro Heart',
    clinicAddress: 'Banjara Hills',
    city: 'Hyderabad',
    state: 'Telangana',
    pincode: '500034',
    phone: '+91 91111 22222',
    clinicPhone: '9111122222',
    email: 'arjun@gshealth.test',
    status: 'Available',
    verificationStatus: 'VERIFIED',
    nextAvailableSlots: const ['11:00 AM'],
    consultationFee: '₹700',
  );

  Map<String, dynamic> docToJson(DoctorModel d) => {
        'id': d.id,
        'userId': d.userId,
        'clinicId': d.clinicId,
        'name': d.name,
        'specialty': d.specialty,
        'qualification': d.qualification,
        'experienceYears': d.experienceYears,
        'clinicName': d.clinicName,
        'clinicAddress': d.clinicAddress,
        'city': d.city,
        'state': d.state,
        'pincode': d.pincode,
        'phone': d.phone,
        'clinicPhone': d.clinicPhone,
        'status': d.status,
        'isAvailable': true,
        'verificationStatus': d.verificationStatus,
      };

  http.Response jsonUtf8Response(Object body, [int statusCode = 200]) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        statusCode,
        headers: const {'content-type': 'application/json; charset=utf-8'},
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.debugHttpClient = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugSearchReferralTargetsOverride = null;
    service = PatientProblemService();
    await service.clearAllData();
    await SessionService().saveSession(
      userId: 'pat-1',
      name: 'Anu',
      email: 'anu@gshealth.test',
      phone: '9888800001',
      role: 'Patient',
      token: 'tok-pat-1',
    );
  });

  tearDown(() async {
    ApiService.debugHttpClient = null;
    ApiService.debugFetchDentistsOverride = null;
    ApiService.debugSearchReferralTargetsOverride = null;
    await SessionService().clearSession();
    await service.clearAllData();
  });

  group('Issue 1: Refer a Friend Doctor Mobile Search & Retry Resilience', () {
    testWidgets('Falls back cleanly to /dentists when /referrals/search fails & Retry recovers after network error', (tester) async {
      service.setDoctorsForTesting([docOther]);

      var failAll = true;
      var fallbackHit = false;
      ApiService.debugHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/referrals/search')) {
          return jsonUtf8Response({'success': false, 'message': 'Upstream timeout'}, 503);
        }
        if (req.url.path.endsWith('/dentists')) {
          if (failAll) {
            return jsonUtf8Response({'success': false}, 503);
          }
          final q = (req.url.queryParameters['search'] ?? '').replaceAll(RegExp(r'\D'), '');
          if (q.contains('9000123456') || q.contains('23456')) {
            fallbackHit = true;
            return jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget)]});
          }
          return jsonUtf8Response({'success': true, 'dentists': []});
        }
        return jsonUtf8Response({'success': true});
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ReferAFriendScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Enter doctor mobile while backend is unreachable -> shows Retry card cleanly
      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), '9000123456');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('referral_search_error')), findsOneWidget);
      expect(find.byKey(const Key('referral_search_retry_btn')), findsOneWidget);

      // Network recovers -> tap Retry -> doctor renders via /dentists fallback and can be selected!
      failAll = false;
      await tester.ensureVisible(find.byKey(const Key('referral_search_retry_btn')));
      await tester.tap(find.byKey(const Key('referral_search_retry_btn')));
      await tester.pumpAndSettle();

      expect(fallbackHit, isTrue);
      expect(find.byKey(const Key('referral_search_error')), findsNothing);
      expect(find.byKey(const Key('referral_doctor_result_doc-search-1')), findsOneWidget);

      // Clear search (X) restores normal directory cleanly before/without changing specialty
      await tester.ensureVisible(find.byIcon(Icons.clear_rounded));
      await tester.tap(find.byIcon(Icons.clear_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('referral_doctor_result_doc-search-2')), findsOneWidget);

      // Search again via fallback and select matching doctor
      await tester.ensureVisible(find.byKey(const ValueKey('referral_doctor_search_input')));
      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), '9000123456');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('referral_doctor_result_doc-search-1')));
      await tester.tap(find.byKey(const Key('referral_doctor_result_doc-search-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('No specific doctor or clinic'), findsOneWidget);
    });

    testWidgets('Rapid queries discard stale delayed /referrals/search response', (tester) async {
      service.setDoctorsForTesting([docOther]);

      final slowCompleter = Completer<Map<String, dynamic>>();
      ApiService.debugSearchReferralTargetsOverride = ({required String query, String specialty = ''}) {
        if (query == '90001') {
          return slowCompleter.future;
        }
        if (query == '9111122222') {
          return Future.value({
            'success': true,
            'doctors': [docToJson(docOther)],
            'clinics': const [],
          });
        }
        return Future.value({'success': true, 'doctors': const [], 'clinics': const []});
      };

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: ReferAFriendScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), '90001');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.enterText(find.byKey(const ValueKey('referral_doctor_search_input')), '9111122222');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('referral_doctor_result_doc-search-2')), findsOneWidget);

      // Resolve old request AFTER new query landed -> must NOT overwrite doc-search-2 with doc-search-1!
      slowCompleter.complete({
        'success': true,
        'doctors': [docToJson(docTarget)],
        'clinics': const [],
      });
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('referral_doctor_result_doc-search-2')), findsOneWidget);
      expect(find.byKey(const Key('referral_doctor_result_doc-search-1')), findsNothing);
    });
  });

  group('Issue 2: Find Doctors Search Stability, Background Sync & Failure Handling', () {
    testWidgets('Doctor found by registered mobile NEVER disappears when background syncDoctorsFromApi completes', (tester) async {
      final slowInitialSync = Completer<List<dynamic>>();
      var initialCall = true;

      ApiService.debugHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/dentists/languages')) {
          return jsonUtf8Response({'success': true, 'languages': ['English', 'Telugu']});
        }
        if (req.url.path.endsWith('/dentists')) {
          final q = req.url.queryParameters['search'] ?? '';
          if (q.isEmpty && initialCall) {
            initialCall = false;
            final list = await slowInitialSync.future;
            return jsonUtf8Response({'success': true, 'dentists': list, 'total': list.length});
          }
          if (q == '9000123456' || q == '23456') {
            return jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget)], 'total': 1});
          }
          return jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget), docToJson(docOther)], 'total': 2});
        }
        return jsonUtf8Response({'success': true});
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: FindDoctorsScreen()),
        ),
      );
      await tester.pump();

      // Patient enters registered mobile number BEFORE initial _refreshDoctorsIfNeeded finishes
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '9000123456');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('doctor_card_doc-search-1')), findsOneWidget);

      // Now slow initial background sync completes (and notifies listeners)!
      slowInitialSync.complete([docToJson(docTarget), docToJson(docOther)]);
      await tester.pumpAndSettle();

      // Trigger another unrelated background syncDoctorsFromApi -> Dr. Kavya Rao MUST REMAIN VISIBLE!
      await service.syncDoctorsFromApi(includeUnavailable: true);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('doctor_card_doc-search-1')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-search-2')), findsNothing);
    });

    testWidgets('Find Doctors discards older slow search response, shows Retry on backend failure, and restores on clear', (tester) async {
      service.setDoctorsForTesting([docOther]);

      final slowQueryCompleter = Completer<http.Response>();
      var shouldFailSearch = false;

      ApiService.debugHttpClient = MockClient((req) async {
        if (req.url.path.endsWith('/dentists/languages')) {
          return jsonUtf8Response({'success': true, 'languages': ['English']});
        }
        if (req.url.path.endsWith('/dentists')) {
          final q = req.url.queryParameters['search'] ?? '';
          if (q == '90001') {
            return slowQueryCompleter.future;
          }
          if (q == '9000123456') {
            if (shouldFailSearch) {
              return jsonUtf8Response({'success': false}, 503);
            }
            return jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget)], 'total': 1});
          }
          if (q == '9111122222') {
            return jsonUtf8Response({'success': true, 'dentists': [docToJson(docOther)], 'total': 1});
          }
          if (q == '0000000000') {
            return jsonUtf8Response({'success': true, 'dentists': [], 'total': 0});
          }
          return jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget), docToJson(docOther)], 'total': 2});
        }
        return jsonUtf8Response({'success': true});
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: FindDoctorsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Rapid queries: older slow '90001' must NOT overwrite newer '9111122222'
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '90001');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '9111122222');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doctor_card_doc-search-2')), findsOneWidget);

      slowQueryCompleter.complete(
        jsonUtf8Response({'success': true, 'dentists': [docToJson(docTarget)], 'total': 1}),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doctor_card_doc-search-2')), findsOneWidget);
      expect(find.byKey(const Key('doctor_card_doc-search-1')), findsNothing);

      // 2. Backend failure for new phone search shows Retry instead of false "No Matching Doctors Found"
      shouldFailSearch = true;
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '9000123456');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('find_doctors_error_state')), findsOneWidget);
      expect(find.byKey(const Key('find_doctors_retry_button')), findsOneWidget);

      // 3. Tap Retry after recovery -> doc-search-1 renders cleanly
      shouldFailSearch = false;
      await tester.ensureVisible(find.byKey(const Key('find_doctors_retry_button')));
      await tester.tap(find.byKey(const Key('find_doctors_retry_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doctor_card_doc-search-1')), findsOneWidget);

      // 4. Genuine empty number shows "No Matching Doctors Found"
      await tester.ensureVisible(find.byKey(const ValueKey('find_doctors_search_input')));
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '0000000000');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.text('No Matching Doctors Found'), findsOneWidget);

      // 5. Clear search restores full list
      await tester.enterText(find.byKey(const ValueKey('find_doctors_search_input')), '');
      await tester.pump(const Duration(milliseconds: 260));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('doctor_card_doc-search-2')), findsOneWidget);
    });
  });
}
