/// Routes GS Health API paths cleanly to their dedicated modular Supabase Edge Function
/// (`/functions/v1/<module>/...`) when targeting Supabase Edge Functions, while leaving
/// legacy Express `/api/v1` or unified `/functions/v1/api` URLs completely untouched.
class EdgeFunctionRouter {
  EdgeFunctionRouter._();

  static const Set<String> modularFunctionNames = {
    'api',
    'auth',
    'appointments',
    'availability',
    'clinics',
    'problem-requests',
    'referrals',
    'records',
    'chat',
    'upload',
    'verification',
    'districts',
    'assignments',
    'specialties',
    'locations',
    'admin',
    'health',
  };

  /// Determines the target modular Supabase Edge Function for any GS Health API path
  /// (relative to `/api/v1` or `/functions/v1`).
  static String resolveFunctionName(String rawPath) {
    final p = rawPath.trim().startsWith('/') ? rawPath.trim() : '/${rawPath.trim()}';
    final lower = p.toLowerCase();

    // 1. Health & OG preview
    if (lower == '/health' || lower == '/gs-health') return 'health';

    // 2. Locations
    if (lower.startsWith('/locations')) return 'locations';

    // 3. Chat
    if (lower.startsWith('/chat')) return 'chat';

    // 4. Upload
    if (lower.startsWith('/upload')) return 'upload';

    // 5. Medical records
    if (lower.startsWith('/records')) return 'records';

    // 6. Referrals & WhatsApp webhooks
    if (lower.startsWith('/referrals') || lower.startsWith('/webhooks/whatsapp')) {
      return 'referrals';
    }

    // 7. Certificate verification (must precede general /admin/dentists & /admin/clinics)
    if (lower.startsWith('/verification') ||
        lower.startsWith('/admin/verification') ||
        lower == '/admin/dentists/verification' ||
        lower == '/admin/doctors/verification' ||
        lower == '/admin/clinics/verification' ||
        RegExp(r'^/admin/(dentists|doctors|clinics)/[^/]+/verify$').hasMatch(lower)) {
      return 'verification';
    }

    // 8. Problem requests
    if (lower.startsWith('/patient/problem-requests') ||
        lower.startsWith('/patient/suggested-dentists') ||
        lower.startsWith('/dentist/assigned-requests') ||
        lower.startsWith('/dentist/problem-requests') ||
        lower.startsWith('/problem-requests') ||
        lower.startsWith('/admin/problem-requests')) {
      return 'problem-requests';
    }

    // 9. Districts & Coordinator Dashboard
    if (lower.startsWith('/districts') ||
        lower.startsWith('/admin/districts') ||
        lower.startsWith('/coordinator/dashboard') ||
        RegExp(r'^/admin/sub-admins/[^/]+/districts').hasMatch(lower)) {
      return 'districts';
    }

    // 10. Assignments & assignment/district reports
    if (lower.startsWith('/patient-assignments') ||
        lower == '/admin/reports/assignment-statistics' ||
        lower == '/admin/reports/districts') {
      return 'assignments';
    }

    // 11. Specialties & AI Triage
    if (lower.startsWith('/specialties') ||
        lower.startsWith('/triage/analyze') ||
        lower.startsWith('/admin/specialties') ||
        lower == '/admin/reports/specialties') {
      return 'specialties';
    }

    // 12. Doctor Availability & Patient Preferences
    if (lower.startsWith('/doctor-availability') ||
        lower.startsWith('/patient/doctor-preferences')) {
      return 'availability';
    }

    // 13. Appointments, Scheduling Rules, Notifications & Visits Calendars
    if (lower.startsWith('/appointments') ||
        lower.startsWith('/scheduling') ||
        lower.startsWith('/notifications') ||
        lower.startsWith('/visits-calendar') ||
        lower.startsWith('/doctor/visits-calendar') ||
        lower.startsWith('/admin/visits-calendar')) {
      return 'appointments';
    }

    // 14. Admin Metrics, Activity Calendars & Data Export
    if (lower.startsWith('/admin/dashboard-metrics') ||
        lower.startsWith('/admin/activity-calendar') ||
        lower.startsWith('/admin/doctor-activity-calendar') ||
        lower.startsWith('/doctor-activity-calendar/admin') ||
        lower.startsWith('/admin/requests-referrals-calendar') ||
        lower.startsWith('/requests-referrals-calendar/admin') ||
        lower.startsWith('/admin/data-export')) {
      return 'admin';
    }

    // 15. Auth, Patients Directory/Tracking & Sub-Admins
    if (lower.startsWith('/auth') ||
        lower.startsWith('/admin/patients') ||
        lower.startsWith('/patients') ||
        lower.startsWith('/doctor/patients') ||
        lower.startsWith('/doctor/my-patients') ||
        lower.startsWith('/dentist/patients') ||
        lower.startsWith('/admin/sub-admins')) {
      return 'auth';
    }

    // 16. Clinics, Doctors & Favourites
    if (lower.startsWith('/clinics') ||
        lower.startsWith('/dentists') ||
        lower.startsWith('/doctors') ||
        lower.startsWith('/admin/dentists') ||
        lower.startsWith('/admin/doctors') ||
        lower.startsWith('/patient/my-doctors') ||
        lower.startsWith('/patient/my-clinics') ||
        lower.startsWith('/doctor/specialists') ||
        lower.startsWith('/doctor/favourite-') ||
        lower.startsWith('/doctor/my-doctors') ||
        lower.startsWith('/doctor/my-clinics') ||
        lower.startsWith('/clinic/')) {
      return 'clinics';
    }

    // Fallback to unified api gateway
    return 'api';
  }

  /// True when a URI targets a Supabase Edge Functions gateway (`/functions/v1/...`).
  static bool isEdgeFunctionsUri(Uri uri) {
    return uri.path.contains('/functions/v1');
  }

  /// Rewrites a modular `/functions/v1/<apiPath>` URI so the first path segment after
  /// `/functions/v1/` is always the exact Supabase Edge Function name.
  ///
  /// Examples:
  /// - `https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/auth/login`
  ///   -> unchanged (`auth` function receives `/auth/login`).
  /// - `https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/dentists`
  ///   -> `https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/clinics/dentists`
  ///   (`clinics` function strips `/clinics` and matches `/dentists`).
  /// - `https://wskeaqayzyyuvuupeiis.supabase.co/functions/v1/api/dentists`
  ///   -> unchanged (unified `api` gateway).
  /// - `https://dentaguru-backend-test.onrender.com/api/v1/dentists`
  ///   -> unchanged (Express backend).
  static Uri rewriteUriForEdgeFunctions(Uri uri) {
    const marker = '/functions/v1';
    final path = uri.path;
    final idx = path.indexOf(marker);
    if (idx < 0) return uri;

    final afterMarker = path.substring(idx + marker.length);
    if (afterMarker.isEmpty || afterMarker == '/') return uri;

    final normalizedSubPath = afterMarker.startsWith('/') ? afterMarker : '/$afterMarker';
    final segments = normalizedSubPath.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return uri;

    // Unified gateway `/functions/v1/api/...` stays as-is
    if (segments.first == 'api') return uri;

    // If caller already prefixed with the target modular function (e.g. `/functions/v1/clinics/dentists`), preserve
    if (modularFunctionNames.contains(segments.first) && segments.length > 1) {
      final remainder = '/${segments.sublist(1).join('/')}';
      final expectedForRemainder = resolveFunctionName(remainder);
      if (expectedForRemainder == segments.first) {
        return uri;
      }
    }

    final targetFn = resolveFunctionName(normalizedSubPath);

    // If first segment already equals targetFn (e.g. /auth/login, /clinics, /appointments/123, /admin/dashboard-metrics), keep as-is!
    if (segments.first == targetFn) {
      return uri;
    }

    // Prefix with `/<targetFn>` so Supabase Edge Gateway routes to the right Edge Function
    final prefix = path.substring(0, idx + marker.length);
    return uri.replace(path: '$prefix/$targetFn$normalizedSubPath');
  }

  /// Convenience builder combining a base URL with an API path (e.g. `'/auth/login'`).
  static Uri buildEndpointUri(String baseUrl, String apiPath, {Map<String, dynamic>? queryParameters}) {
    final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final cleanPath = apiPath.trim().startsWith('/') ? apiPath.trim() : '/${apiPath.trim()}';
    final raw = Uri.parse('$cleanBase$cleanPath');
    final rewritten = rewriteUriForEdgeFunctions(raw);
    if (queryParameters == null || queryParameters.isEmpty) return rewritten;
    return rewritten.replace(
      queryParameters: queryParameters.map((k, v) => MapEntry(k, v.toString())),
    );
  }
}
