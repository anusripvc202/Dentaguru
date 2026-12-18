import 'dart:convert';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:dentaguru/core/services/api_service.dart';
import 'package:dentaguru/core/utils/pagination_helper.dart';
import 'package:dentaguru/core/widgets/gs_cached_network_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase B Pagination Helper & ApiService Pagination Integration', () {
    test('1. ApiPaginationMeta parses backend pagination payload accurately', () {
      final meta = ApiPaginationMeta.fromJson({
        'page': 2,
        'limit': 25,
        'total': 65,
        'totalPages': 3,
        'hasMore': true,
      });
      expect(meta.page, 2);
      expect(meta.limit, 25);
      expect(meta.total, 65);
      expect(meta.totalPages, 3);
      expect(meta.hasMore, isTrue);
      expect(meta.nextPage, 3);
    });

    test('2. mergePaginatedById prevents duplicates across overlapping pages and preserves order', () {
      final page1 = [
        {'id': 'c-1', 'name': 'Clinic A'},
        {'id': 'c-2', 'name': 'Clinic B'},
      ];
      final page2 = [
        {'id': 'c-2', 'name': 'Clinic B duplicate'},
        {'id': 'c-3', 'name': 'Clinic C'},
      ];
      final merged = mergePaginatedById<Map<String, String>>(
        page1,
        page2,
        (item) => item['id'] ?? '',
      );
      expect(merged.length, 3);
      expect(merged.map((e) => e['id']).toList(), ['c-1', 'c-2', 'c-3']);
    });

    test('3. ApiService.fetchClinics sends page/limit query params and records pagination metadata', () async {
      Uri? capturedUri;
      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        return http.Response(
          jsonEncode({
            'success': true,
            'count': 2,
            'totalCount': 52,
            'pagination': {
              'page': 2,
              'limit': 25,
              'total': 52,
              'totalPages': 3,
              'hasMore': true,
            },
            'clinics': [
              {'id': 'cl-26', 'clinic_name': 'Smile Care 26'},
              {'id': 'cl-27', 'clinic_name': 'Smile Care 27'},
            ],
          }),
          200,
        );
      });

      final clinics = await ApiService().fetchClinics(
        client: mockClient,
        page: 2,
        limit: 25,
      );

      expect(capturedUri?.queryParameters['page'], '2');
      expect(capturedUri?.queryParameters['limit'], '25');
      expect(clinics.length, 2);

      final meta = ApiService().getLastPagination('clinics');
      expect(meta, isNotNull);
      expect(meta!.page, 2);
      expect(meta.limit, 25);
      expect(meta.total, 52);
      expect(meta.hasMore, isTrue);
    });

    test('4. Legacy ApiService.fetchClinics (no explicit page) traverses all pages without stopping at 50', () async {
      final requestedPages = <String>[];
      final mockClient = MockClient((request) async {
        final p = request.url.queryParameters['page'] ?? '1';
        requestedPages.add(p);
        if (p == '1') {
          return http.Response(
            jsonEncode({
              'success': true,
              'count': 50,
              'totalCount': 65,
              'pagination': {'page': 1, 'limit': 50, 'total': 65, 'totalPages': 2, 'hasMore': true},
              'clinics': List.generate(50, (i) => {'id': 'cl-${i + 1}', 'clinic_name': 'Clinic ${i + 1}'}),
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'count': 15,
            'totalCount': 65,
            'pagination': {'page': 2, 'limit': 50, 'total': 65, 'totalPages': 2, 'hasMore': false},
            'clinics': List.generate(15, (i) => {'id': 'cl-${i + 51}', 'clinic_name': 'Clinic ${i + 51}'}),
          }),
          200,
        );
      });

      final allClinics = await ApiService().fetchClinics(client: mockClient);
      expect(requestedPages, ['1', '2']);
      expect(allClinics.length, 65);
      expect((allClinics.last as Map)['id'], 'cl-65');
    });

    test('5. GsImageCacheManager configures bounded global image cache and supports eviction', () {
      GsImageCacheManager.configureGlobalImageCache();
      expect(PaintingBinding.instance.imageCache.maximumSize, GsImageCacheManager.maxCachedImages);
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, GsImageCacheManager.maxCacheBytes);
      // Eviction must succeed safely without throwing
      GsImageCacheManager.evictImageUrl('https://ojinzcdldwugpnxrnjcq.supabase.co/storage/v1/object/public/dentaguru-storage/clinics/c1.jpg');
    });
  });
}
