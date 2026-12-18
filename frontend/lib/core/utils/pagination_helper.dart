/// Reusable pagination metadata and deduplication helper for GS Health (Phase B).
class ApiPaginationMeta {
  final int page;
  final int limit;
  final int total;
  final int totalPages;
  final bool hasMore;

  const ApiPaginationMeta({
    required this.page,
    required this.limit,
    required this.total,
    required this.totalPages,
    required this.hasMore,
  });

  factory ApiPaginationMeta.fromJson(Map<String, dynamic> json) {
    final page = _parseInt(json['page'], 1);
    final limit = _parseInt(json['limit'] ?? json['pageSize'], 50);
    final total = _parseInt(json['total'] ?? json['totalItems'] ?? json['totalCount'], 0);
    final totalPages = _parseInt(
      json['totalPages'],
      total == 0 ? 0 : ((total + limit - 1) ~/ (limit > 0 ? limit : 1)),
    );
    final hasMore = json['hasMore'] is bool
        ? json['hasMore'] as bool
        : (page < totalPages);
    return ApiPaginationMeta(
      page: page,
      limit: limit,
      total: total,
      totalPages: totalPages,
      hasMore: hasMore,
    );
  }

  static int _parseInt(dynamic raw, int fallback) {
    if (raw is int) return raw;
    if (raw == null) return fallback;
    return int.tryParse(raw.toString().trim()) ?? fallback;
  }

  int get nextPage => page + 1;
}

/// Merges a newly fetched page of items into an existing list while preventing
/// duplicate records across overlapping page boundaries and preserving order.
List<T> mergePaginatedById<T>(
  List<T> existing,
  List<T> incoming,
  String Function(T item) idOf,
) {
  final seen = <String>{};
  final merged = <T>[];
  for (final item in existing) {
    final id = idOf(item).trim();
    if (id.isEmpty || seen.add(id)) {
      merged.add(item);
    }
  }
  for (final item in incoming) {
    final id = idOf(item).trim();
    if (id.isEmpty || seen.add(id)) {
      merged.add(item);
    }
  }
  return merged;
}

/// Fetches page 1 and, if [hasMore] is true, sequentially fetches remaining pages
/// up to [maxPages] while deduplicating records across page boundaries.
/// Guarantees existing screens never silently truncate at the first 50 records.
Future<List<T>> fetchRemainingPaginatedPages<T>({
  required List<T> firstPageItems,
  required ApiPaginationMeta? firstPageMeta,
  required String Function(T item) idOf,
  required Future<({List<T> items, ApiPaginationMeta? meta})> Function(int nextPage) fetchPage,
  int maxPages = 10,
}) async {
  var accumulated = mergePaginatedById<T>(const [], firstPageItems, idOf);
  var meta = firstPageMeta;
  int pagesFetched = 1;
  while (meta != null && meta.hasMore && pagesFetched < maxPages) {
    final next = await fetchPage(meta.nextPage);
    if (next.items.isEmpty) break;
    accumulated = mergePaginatedById<T>(accumulated, next.items, idOf);
    meta = next.meta;
    pagesFetched++;
  }
  return accumulated;
}
