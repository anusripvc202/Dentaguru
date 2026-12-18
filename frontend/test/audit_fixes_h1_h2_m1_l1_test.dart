import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/services/patient_problem_service.dart';
import 'package:dentaguru/core/utils/pagination_helper.dart';
import 'package:dentaguru/core/utils/realtime_filter_helper.dart';
import 'package:dentaguru/core/widgets/gs_cached_network_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('H-1: Multi-page Pagination Traversal (1, 50, 65, 150, 500, >500)', () {
    test('fetchRemainingPaginatedPages handles 1, 50, 65, 150, 500, and >500 records cleanly', () async {
      for (final total in [1, 50, 65, 150, 500, 600]) {
        const limit = 50;
        final pagesFetched = <int>[];
        Future<({List<Map<String, dynamic>> items, ApiPaginationMeta? meta})> loadPage(int p) async {
          pagesFetched.add(p);
          final start = (p - 1) * limit;
          final end = (start + limit) > total ? total : (start + limit);
          final items = [
            for (int i = start; i < end; i++) {'id': 'item-${i + 1}', 'seq': i + 1},
          ];
          final totalPages = (total + limit - 1) ~/ limit;
          final meta = ApiPaginationMeta(
            page: p,
            limit: limit,
            total: total,
            totalPages: totalPages,
            hasMore: end < total,
          );
          return (items: items, meta: meta);
        }

        final first = await loadPage(1);
        final all = await fetchRemainingPaginatedPages<Map<String, dynamic>>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (m) => m['id'].toString(),
          fetchPage: loadPage,
        );

        final expectedCount = total > 500 ? 500 : total;
        expect(all.length, expectedCount, reason: 'Failed for total=$total');
        expect(all.first['seq'], 1);
        expect(all.last['seq'], expectedCount);
        expect(all.map((e) => e['id']).toSet().length, expectedCount);
      }
    });

    test('ApiService.fetchDentistsWithStatus traverses >1 page when page==null and exact page when page!=null', () async {
      final api = ApiService();
      final requestedPages = <String>[];
      ApiService.debugHttpClient = MockClient((request) async {
        final p = request.url.queryParameters['page'] ?? '1';
        requestedPages.add(p);
        if (p == '1') {
          return http.Response(
            jsonEncode({
              'success': true,
              'total': 65,
              'page': 1,
              'limit': 50,
              'hasMore': true,
              'pagination': {'page': 1, 'limit': 50, 'total': 65, 'totalPages': 2, 'hasMore': true},
              'dentists': List.generate(50, (i) => {'id': 'doc-${i + 1}', 'name': 'Dr. ${i + 1}'}),
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'total': 65,
            'page': 2,
            'limit': 50,
            'hasMore': false,
            'pagination': {'page': 2, 'limit': 50, 'total': 65, 'totalPages': 2, 'hasMore': false},
            'dentists': List.generate(15, (i) => {'id': 'doc-${i + 51}', 'name': 'Dr. ${i + 51}'}),
          }),
          200,
        );
      });

      try {
        // Legacy unpaged call traverses all 65 doctors across pages 1 & 2
        final all = await api.fetchDentists();
        expect(requestedPages, ['1', '2']);
        expect(all.length, 65);
        expect(api.getLastPagination('dentists')?.hasMore, isFalse);

        // Explicit page: 2 fetches ONLY page 2
        requestedPages.clear();
        final p2 = await api.fetchDentists(page: 2, limit: 50);
        expect(requestedPages, ['2']);
        expect(p2.length, 15);
      } finally {
        ApiService.debugHttpClient = null;
      }
    });

    test('ApiService.fetchAppointments, fetchMedicalRecordsWithStatus, fetchNotifications, and fetchAdminProblemRequests traverse multi-page results', () async {
      final api = ApiService();
      ApiService.debugHttpClient = MockClient((request) async {
        final p = request.url.queryParameters['page'] ?? '1';
        final path = request.url.path;
        final isPage1 = p == '1';
        final pagination = {'page': int.parse(p), 'limit': 50, 'total': 60, 'totalPages': 2, 'hasMore': isPage1};
        final count = isPage1 ? 50 : 10;
        final offset = isPage1 ? 0 : 50;

        if (path.endsWith('/appointments')) {
          return http.Response(jsonEncode({
            'success': true,
            'pagination': pagination,
            'appointments': List.generate(count, (i) => {'id': 'appt-${offset + i + 1}'}),
          }), 200);
        }
        if (path.endsWith('/records')) {
          return http.Response(jsonEncode({
            'success': true,
            'pagination': pagination,
            'records': List.generate(count, (i) => {'id': 'rec-${offset + i + 1}', 'title': 'R${offset + i + 1}'}),
          }), 200);
        }
        if (path.endsWith('/notifications')) {
          return http.Response(jsonEncode({
            'success': true,
            'pagination': pagination,
            'notifications': List.generate(count, (i) => {'id': 'notif-${offset + i + 1}', 'title': 'N${offset + i + 1}'}),
          }), 200);
        }
        if (path.endsWith('/admin/problem-requests')) {
          return http.Response(jsonEncode({
            'success': true,
            'pagination': pagination,
            'requests': List.generate(count, (i) => {'id': 'req-${offset + i + 1}'}),
          }), 200);
        }
        return http.Response('{}', 404);
      });

      try {
        final appts = await api.fetchAppointments(patientId: 'pat-1');
        expect(appts.length, 60);

        final recs = await api.fetchMedicalRecordsWithStatus(patientId: 'pat-1');
        expect((recs['records'] as List).length, 60);

        final notifs = await api.fetchNotifications(role: 'Patient', userId: 'pat-1');
        expect(notifs.length, 60);

        final reqs = await api.fetchAdminProblemRequests();
        expect(reqs.length, 60);
      } finally {
        ApiService.debugHttpClient = null;
      }
    });
  });

  group('H-2 & L-1: Realtime Notification Recipient Filtering & Hydration', () {
    test('Doctor & Clinic notification recipient lists include entity ID, users.id, and valid broadcasts', () {
      const docUuid = '11111111-1111-1111-1111-111111111111';
      const userUuid = '22222222-2222-2222-2222-222222222222';
      const clinicUuid = '33333333-3333-3333-3333-333333333333';

      final docTargets = RealtimeFilterHelper.buildDoctorNotificationRecipients(
        dentistId: docUuid,
        userId: userUuid,
      );
      expect(docTargets, containsAll([docUuid, userUuid, 'ALL']));
      expect(docTargets, isNot(contains('ALL_CLINICS')));

      final docFilter = RealtimeFilterHelper.buildRecipientIdFilter(docTargets);
      expect(docFilter, isNotNull);
      expect(docFilter!.type, PostgresChangeFilterType.inFilter);
      expect(docFilter.column, 'recipient_id');

      final clinicTargets = RealtimeFilterHelper.buildClinicNotificationRecipients(
        clinicId: clinicUuid,
        userId: userUuid,
      );
      expect(clinicTargets, containsAll([clinicUuid, userUuid, 'ALL', 'ALL_CLINICS']));

      // Before profile hydration (only session userId available), still includes userId + broadcasts
      final preHydrationTargets = RealtimeFilterHelper.buildDoctorNotificationRecipients(
        dentistId: null,
        userId: userUuid,
      );
      expect(preHydrationTargets, [userUuid, 'ALL']);
    });
  });

  group('M-1: Image Cache Eviction on Profile Photo Updates', () {
    test('Evicts previous & updated URLs on success, and NEVER evicts on failed update', () async {
      final evicted = <String>[];
      GsImageCacheManager.debugEvictUrlOverride = evicted.add;

      final svc = PatientProblemService();
      svc.setDoctorsForTesting([
        DoctorModel(
          id: 'doc-cache-1',
          userId: 'user-cache-1',
          name: 'Dr. Cache Test',
          specialty: 'General Dentistry',
          qualification: 'BDS',
          experienceYears: 5,
          rating: 4.8,
          reviewCount: 10,
          clinicName: 'GS Clinic',
          phone: '9876543210',
          email: 'doc@gshealth.test',
          status: 'Available',
          nextAvailableSlots: const ['10:00 AM'],
          consultationFee: '300',
          city: 'Hyderabad',
          profileImageUrl: 'https://ojinzcdldwugpnxrnjcq.supabase.co/storage/v1/object/public/dentaguru-storage/doctors/old.jpg',
        ),
      ]);

      try {
        // 1. Failed update must NOT evict existing cached image
        ApiService.debugUpdateDoctorProfileOverride = (_, __) async => {
              'success': false,
              'message': 'Simulated upload failure',
            };
        final failRes = await svc.updateDoctorProfessionalProfile(
          doctorId: 'doc-cache-1',
          profilePhotoDataUri: 'data:image/jpeg;base64,/9j/4AAQ',
        );
        expect(failRes['success'], isFalse);
        expect(evicted, isEmpty);

        // 2. Successful update MUST evict previous URL
        ApiService.debugUpdateDoctorProfileOverride = (_, __) async => {
              'success': true,
              'doctor': {
                'id': 'doc-cache-1',
                'profilePhoto': 'https://ojinzcdldwugpnxrnjcq.supabase.co/storage/v1/object/public/dentaguru-storage/doctors/new.jpg',
              },
            };
        final okRes = await svc.updateDoctorProfessionalProfile(
          doctorId: 'doc-cache-1',
          profilePhotoDataUri: 'data:image/jpeg;base64,/9j/4AAQ',
        );
        expect(okRes['success'], isTrue);
        expect(
          evicted,
          contains('https://ojinzcdldwugpnxrnjcq.supabase.co/storage/v1/object/public/dentaguru-storage/doctors/old.jpg'),
        );
      } finally {
        GsImageCacheManager.debugEvictUrlOverride = null;
        ApiService.debugUpdateDoctorProfileOverride = null;
      }
    });
  });
}
