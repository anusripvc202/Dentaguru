import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../utils/clinic_directions_helper.dart';
import '../utils/doctor_search_helper.dart';
import '../utils/pagination_helper.dart';
import '../utils/edge_function_router.dart';
import '../constants/api_constants.dart';
import '../constants/booking_rules_config.dart';
import '../models/medical_specialty_model.dart';
import 'analytics_service.dart';
import 'session_service.dart';
import 'supabase_service.dart';

class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  String? _authToken;
  final Map<String, ApiPaginationMeta> _lastPaginationByEndpoint = {};

  /// Returns the latest server-supplied pagination metadata (`page`, `limit`,
  /// `total`, `totalPages`, `hasMore`) for a list endpoint key (e.g. `'patients'`,
  /// `'clinics'`, `'dentists'`, `'notifications'`).
  ApiPaginationMeta? getLastPagination(String endpointKey) =>
      _lastPaginationByEndpoint[endpointKey];

  void _recordPagination(String endpointKey, dynamic rawPagination) {
    if (rawPagination is Map) {
      _lastPaginationByEndpoint[endpointKey] =
          ApiPaginationMeta.fromJson(Map<String, dynamic>.from(rawPagination));
    }
  }

  void setAuthToken(String token) {
    _authToken = token;
  }

  void clearAuthToken() {
    _authToken = null;
  }

  String? get currentToken {
    if (_authToken != null && _authToken!.isNotEmpty) return _authToken;
    final sessionToken = SessionService().currentSession?.token;
    if (sessionToken != null && sessionToken.trim().isNotEmpty) {
      return sessionToken.trim();
    }
    return SupabaseService.safeClient?.auth.currentSession?.accessToken;
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String refreshToken)? debugRefreshAuthTokenOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? debugFetchActiveSessionsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? sessionId})? debugLogoutCurrentDeviceOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String sessionId})? debugRevokeDeviceSessionOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({bool keepCurrent})? debugLogoutAllDevicesOverride;

  @visibleForTesting
  static http.Client? debugHttpClient;

  /// Explicit Migration 09 safe-column projection for direct PostgREST `public.users` reads.
  /// Strictly excludes `password`, `password_hash`, `refresh_tokens`, `device_token`,
  /// `biometric_token`, and `permissions`.
  static const String _safeUsersSelectColumns =
      'id, name, email, phone, role, status, state, city, pincode, latitude, longitude, '
      'age, gender, blood_group, emergency_contact, referral_code, wallet_balance, '
      'loyalty_points, created_at, updated_at';

  /// Explicit Migration 09 safe-column projection for embedded PostgREST `users(...)` joins.
  static const String _safeUsersJoinColumns =
      'id, name, email, phone, role, status, state, city, pincode, district, district_id, languages, latitude, longitude, created_at';

  /// Explicit Migration 21 safe-column projection for direct PostgREST `public.dentists` reads.
  /// Strictly excludes private verification certificate paths/buckets, personal phones, and sensitive fees.
  static const String _safeDentistsSelectColumns =
      'id, user_id, clinic_id, speciality, qualifications, experience_years, bio, languages, '
      'availability_status, clinic_phone, city, district, state, pincode, verification_status, '
      'verified, status, rating, total_reviews, online_consultation_enabled, '
      'in_person_consultation_enabled, created_at, updated_at';

  /// Explicit Migration 21 safe-column projection for direct PostgREST `public.clinics` reads.
  static const String _safeClinicsSelectColumns =
      'id, user_id, clinic_name, location, clinic_address, city, district, state, pincode, '
      'latitude, longitude, phone, services, verification_status, verified, cover_image_url, created_at';

  Uri _prepareEdgeUri(Uri uri) => EdgeFunctionRouter.rewriteUriForEdgeFunctions(uri);

  Map<String, String>? _prepareEdgeHeaders(Uri uri, Map<String, String>? headers) {
    if (!EdgeFunctionRouter.isEdgeFunctionsUri(uri)) return headers;
    final next = <String, String>{...?headers};
    if (!next.containsKey('apikey')) {
      try {
        final anonKey = ApiConstants.supabaseAnonKey.trim();
        if (anonKey.isNotEmpty) next['apikey'] = anonKey;
      } catch (_) {}
    }
    return next;
  }

  Future<http.Response> _httpGet(Uri uri, {Map<String, String>? headers}) {
    final target = _prepareEdgeUri(uri);
    final hdrs = _prepareEdgeHeaders(target, headers);
    final override = debugHttpClient;
    return override != null ? override.get(target, headers: hdrs) : http.get(target, headers: hdrs);
  }

  Future<http.Response> _httpPost(Uri uri, {Map<String, String>? headers, Object? body}) {
    final target = _prepareEdgeUri(uri);
    final hdrs = _prepareEdgeHeaders(target, headers);
    final override = debugHttpClient;
    return override != null ? override.post(target, headers: hdrs, body: body) : http.post(target, headers: hdrs, body: body);
  }

  Future<http.Response> _httpPut(Uri uri, {Map<String, String>? headers, Object? body}) {
    final target = _prepareEdgeUri(uri);
    final hdrs = _prepareEdgeHeaders(target, headers);
    final override = debugHttpClient;
    return override != null ? override.put(target, headers: hdrs, body: body) : http.put(target, headers: hdrs, body: body);
  }

  Future<http.Response> _httpPatch(Uri uri, {Map<String, String>? headers, Object? body}) {
    final target = _prepareEdgeUri(uri);
    final hdrs = _prepareEdgeHeaders(target, headers);
    final override = debugHttpClient;
    return override != null ? override.patch(target, headers: hdrs, body: body) : http.patch(target, headers: hdrs, body: body);
  }

  Future<http.Response> _httpDelete(Uri uri, {Map<String, String>? headers, Object? body}) {
    final target = _prepareEdgeUri(uri);
    final hdrs = _prepareEdgeHeaders(target, headers);
    final override = debugHttpClient;
    return override != null ? override.delete(target, headers: hdrs, body: body) : http.delete(target, headers: hdrs, body: body);
  }

  /// Exchanges a stored refresh token for a fresh JWT access token (+ rotated refresh token).
  Future<Map<String, dynamic>> refreshAuthToken(String refreshToken) async {
    final cleanRefresh = refreshToken.trim();
    if (cleanRefresh.isEmpty) {
      return {'success': false, 'message': 'Refresh token missing.'};
    }
    final override = debugRefreshAuthTokenOverride;
    if (override != null) {
      return override(cleanRefresh);
    }
    try {
      final url = Uri.parse('${ApiConstants.baseUrl}/auth/refresh');
      final response = await _httpPost(
        url,
        headers: const {'Content-Type': 'application/json', 'Cache-Control': 'no-cache'},
        body: jsonEncode({'refreshToken': cleanRefresh}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      }
      Map<String, dynamic> errBody = {};
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) errBody = Map<String, dynamic>.from(parsed);
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (errBody['code'] != null) 'code': errBody['code'],
        if (errBody['message'] != null) 'message': errBody['message'],
      };
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Detects backend `401 SESSION_REVOKED` / `SESSION_EXPIRED` responses and triggers
  /// local cleanup + redirect notification on a remotely revoked device.
  void _handlePossibleSessionRevocation(int statusCode, dynamic decodedBody) {
    if (statusCode != 401 || decodedBody is! Map) return;
    final code = (decodedBody['code'] ?? '').toString().trim().toUpperCase();
    if (code == 'SESSION_REVOKED' || code == 'SESSION_EXPIRED') {
      final msg = decodedBody['message']?.toString();
      unawaited(SessionService().handleRemoteSessionRevocation(message: msg));
    }
  }

  /// Fetch all active device sessions belonging to the authenticated account.
  Future<Map<String, dynamic>> fetchActiveDeviceSessions() async {
    if (debugFetchActiveSessionsOverride != null) {
      return debugFetchActiveSessionsOverride!();
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/sessions'));
      final response = await http
          .get(url, headers: _headers)
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      _handlePossibleSessionRevocation(response.statusCode, data);
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data is Map && data['code'] != null) 'code': data['code'],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to load active devices.',
        'sessions': const <dynamic>[],
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to reach server to load active devices.',
        'sessions': const <dynamic>[],
      };
    }
  }

  /// Revoke ONLY the current device session on the backend (preserves all other logged-in devices).
  Future<Map<String, dynamic>> logoutCurrentDevice({String? sessionId, String? fcmToken}) async {
    if (debugLogoutCurrentDeviceOverride != null) {
      return debugLogoutCurrentDeviceOverride!(sessionId: sessionId);
    }
    if ((currentToken ?? '').trim().isEmpty) {
      return {'success': true, 'revoked': false};
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/logout'));
      final response = await http
          .post(
            url,
            headers: _headers,
            body: jsonEncode({
              if (sessionId != null && sessionId.trim().isNotEmpty) 'sessionId': sessionId.trim(),
              if (fcmToken != null && fcmToken.trim().isNotEmpty) 'fcmToken': fcmToken.trim(),
            }),
          )
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data is Map && data['code'] != null) 'code': data['code'],
        'message': (data is Map ? data['message'] : null) ?? 'Logout request failed.',
      };
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Remotely log out a selected device session belonging to the authenticated account.
  Future<Map<String, dynamic>> revokeDeviceSession({required String sessionId}) async {
    final cleanSid = sessionId.trim();
    if (cleanSid.isEmpty) {
      return {'success': false, 'message': 'Session ID is required.'};
    }
    if (debugRevokeDeviceSessionOverride != null) {
      return debugRevokeDeviceSessionOverride!(sessionId: cleanSid);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/sessions/${Uri.encodeComponent(cleanSid)}'));
      final response = await http
          .delete(url, headers: _headers)
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data is Map && data['code'] != null) 'code': data['code'],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to log out selected device.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Unable to reach server to log out device.'};
    }
  }

  /// Revoke all active device sessions for the authenticated account.
  Future<Map<String, dynamic>> logoutAllDeviceSessions({bool keepCurrent = false}) async {
    if (debugLogoutAllDevicesOverride != null) {
      return debugLogoutAllDevicesOverride!(keepCurrent: keepCurrent);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/sessions/logout-all'));
      final response = await http
          .post(
            url,
            headers: _headers,
            body: jsonEncode({'keepCurrent': keepCurrent}),
          )
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data is Map && data['code'] != null) 'code': data['code'],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to log out all devices.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Unable to reach server to log out all devices.'};
    }
  }

  Map<String, String> get _headers {
    final token = currentToken;
    String edgeApiKey = '';
    if (ApiConstants.isUsingEdgeFunctions) {
      try {
        edgeApiKey = ApiConstants.supabaseAnonKey.trim();
      } catch (_) {}
    }
    return {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-cache',
      if (edgeApiKey.isNotEmpty) 'apikey': edgeApiKey,
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Map<String, String> _headersWithUser([String? userIdOverride]) {
    final effectiveUserId = (userIdOverride != null && userIdOverride.trim().isNotEmpty)
        ? userIdOverride.trim()
        : (SessionService().currentSession?.userId.trim().isNotEmpty == true
            ? SessionService().currentSession!.userId.trim()
            : (SupabaseService.safeCurrentUser?.id ?? '').trim());
    final base = _headers;
    return {
      ...base,
      if (effectiveUserId.isNotEmpty) 'x-user-id': effectiveUserId,
    };
  }


  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String name,
    required String phone,
    String? email,
    String? password,
    String role,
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
    String? city,
    String? pincode,
    double? latitude,
    double? longitude,
    String? qualification,
    int? experienceYears,
    String? profilePhoto,
    List<String>? languages,
    String? referralCode,
  })? debugRegisterOverride;

  @visibleForTesting
  static Map<String, dynamic>? debugLastRegisterPayload;

  /// Register a new user (Patient, Dentist, Clinic, Admin) in Supabase via Backend API
  Future<Map<String, dynamic>> registerUser({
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
  }) async {
    debugLastRegisterPayload = {
      'name': name,
      'phone': phone,
      if (personalPhone != null) 'personalPhone': personalPhone,
      if (personalPhoneCountryCode != null) 'personalPhoneCountryCode': personalPhoneCountryCode,
      if (clinicPhone != null) 'clinicPhone': clinicPhone,
      if (clinicPhoneCountryCode != null) 'clinicPhoneCountryCode': clinicPhoneCountryCode,
      if (useSameContactNumber != null) 'useSameContactNumber': useSameContactNumber,
      'email': email,
      'role': role,
      'specialty': specialty,
      'clinicId': clinicId,
      'clinicName': clinicName,
      'clinicAddress': clinicAddress,
      'location': location,
      'state': state,
      'district': district,
      'districtId': districtId,
      'city': city,
      'pincode': pincode,
      if (country != null && country.trim().isNotEmpty) 'country': country.trim(),
      if (placeId != null && placeId.trim().isNotEmpty) 'placeId': placeId.trim(),
      'latitude': latitude,
      'longitude': longitude,
      'qualification': qualification,
      'experienceYears': experienceYears,
      'languages': languages,
      if (preferredLanguage != null) 'preferredLanguage': preferredLanguage,
      if (departmentIds != null) 'departmentIds': departmentIds,
      if (departments != null) 'departments': departments,
      if (certificateFileBase64 != null) 'certificateFileBase64': certificateFileBase64,
      if (certificateFileName != null) 'certificateFileName': certificateFileName,
      if (certificateMimeType != null) 'certificateMimeType': certificateMimeType,
      if (certificateType != null) 'certificateType': certificateType,
    };
    final registerOverride = debugRegisterOverride;
    if (registerOverride != null) {
      return registerOverride(
        name: name,
        phone: phone,
        email: email,
        password: password,
        role: role,
        age: age,
        gender: gender,
        bloodGroup: bloodGroup,
        emergencyContact: emergencyContact,
        specialty: specialty,
        licenseNumber: licenseNumber,
        clinicId: clinicId,
        clinicName: clinicName,
        clinicAddress: clinicAddress,
        consultationFee: consultationFee,
        bio: bio,
        location: location,
        state: state,
        city: city,
        pincode: pincode,
        latitude: latitude,
        longitude: longitude,
        qualification: qualification,
        experienceYears: experienceYears,
        profilePhoto: profilePhoto,
        languages: languages,
        referralCode: referralCode,
      );
    }
    final rawDigits = phone.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final cleanDigits = (rawDigits.length == 12 && rawDigits.startsWith('91'))
        ? rawDigits.substring(2)
        : ((rawDigits.length == 11 && rawDigits.startsWith('0'))
            ? rawDigits.substring(1)
            : rawDigits);
    final cleanPhone = cleanDigits.isNotEmpty ? cleanDigits : phone.trim();

    if (cleanPhone.isEmpty || cleanDigits.length < 10) {
      return {
        'success': false,
        'message': 'Please enter a valid 10-digit mobile phone number.'
      };
    }

    final bool isPatientRegistration = role.trim().toLowerCase() == 'patient';
    final List<String> cleanedInputLangs = (languages ?? const <String>[])
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final List<String> effectiveLanguages = cleanedInputLangs.isNotEmpty
        ? cleanedInputLangs
        : (isPatientRegistration ? <String>[] : <String>['English']);
    final String effectivePreferredLanguage =
        (preferredLanguage != null && preferredLanguage.trim().isNotEmpty)
            ? preferredLanguage.trim()
            : effectiveLanguages.join(', ');

    final cleanLocation = (location != null && location.trim().isNotEmpty) ? location.trim() : null;
    final cleanClinicAddress = (clinicAddress != null && clinicAddress.trim().isNotEmpty) ? clinicAddress.trim() : null;
    final cleanState = (state != null && state.trim().isNotEmpty) ? state.trim() : null;

    final cleanEmail = (email != null && email.trim().isNotEmpty && email.contains('@'))
        ? email.trim()
        : 'user_${cleanDigits.isNotEmpty ? cleanDigits : DateTime.now().millisecondsSinceEpoch}@dentaguru.internal';
    final cleanPassword = (password != null && password.trim().isNotEmpty) ? password.trim() : 'Passwordless_${cleanPhone.replaceAll('+', '')}';

    final payload = jsonEncode({
      'name': name.trim(),
      'email': cleanEmail,
      'password': cleanPassword,
      'phone': cleanPhone,
      'role': role,
      if (personalPhone != null && personalPhone.trim().isNotEmpty) 'personalPhone': personalPhone.trim(),
      if (personalPhoneCountryCode != null && personalPhoneCountryCode.trim().isNotEmpty) 'personalPhoneCountryCode': personalPhoneCountryCode.trim(),
      if (clinicPhone != null && clinicPhone.trim().isNotEmpty) 'clinicPhone': clinicPhone.trim(),
      if (clinicPhoneCountryCode != null && clinicPhoneCountryCode.trim().isNotEmpty) 'clinicPhoneCountryCode': clinicPhoneCountryCode.trim(),
      if (useSameContactNumber != null) 'useSameContactNumber': useSameContactNumber,
      if (age != null) 'age': age,
      if (gender != null) 'gender': gender,
      if (bloodGroup != null) 'bloodGroup': bloodGroup,
      if (emergencyContact != null) 'emergencyContact': emergencyContact,
      if (specialty != null) 'specialty': specialty,
      if (licenseNumber != null && licenseNumber.trim().isNotEmpty) 'licenseNumber': licenseNumber.trim(),
      if (clinicId != null && clinicId.trim().isNotEmpty) 'clinicId': clinicId.trim(),
      if (clinicName != null) 'clinicName': clinicName,
      if (cleanClinicAddress != null) 'clinicAddress': cleanClinicAddress,
      if (consultationFee != null && consultationFee.trim().isNotEmpty) 'consultationFee': consultationFee.trim(),
      if (bio != null && bio.trim().isNotEmpty) 'bio': bio.trim(),
      if (cleanLocation != null) 'location': cleanLocation,
      if (cleanState != null) 'state': cleanState,
      if (district != null && district.trim().isNotEmpty) 'district': district.trim(),
      if (districtId != null && districtId.trim().isNotEmpty) 'districtId': districtId.trim(),
      if (city != null) 'city': city,
      if (pincode != null) 'pincode': pincode,
      if (country != null && country.trim().isNotEmpty) 'country': country.trim(),
      if (placeId != null && placeId.trim().isNotEmpty) 'placeId': placeId.trim(),
      if (placeId != null && placeId.trim().isNotEmpty) 'place_id': placeId.trim(),
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (qualification != null) 'qualification': qualification,
      if (experienceYears != null) 'experienceYears': experienceYears,
      if (profilePhoto != null) 'profilePhoto': profilePhoto,
      'languages': effectiveLanguages,
      'preferredLanguage': effectivePreferredLanguage,
      'preferred_language': effectivePreferredLanguage,
      if (departmentIds != null) 'departmentIds': departmentIds,
      if (departments != null) 'departments': departments,
      if (departments != null) 'services': departments,
      if (certificateFileBase64 != null && certificateFileBase64.trim().isNotEmpty)
        'certificateFileBase64': certificateFileBase64.trim(),
      if (certificateFileName != null && certificateFileName.trim().isNotEmpty)
        'certificateFileName': certificateFileName.trim(),
      if (certificateMimeType != null && certificateMimeType.trim().isNotEmpty)
        'certificateMimeType': certificateMimeType.trim(),
      if (certificateType != null && certificateType.trim().isNotEmpty)
        'certificateType': certificateType.trim(),
      if (referralCode != null && referralCode.trim().isNotEmpty) 'referralCode': referralCode.trim(),
    });

    try {
      final url = Uri.parse(ApiConstants.register);
      debugPrint('🌐 Sending Register Request to: $url');

      final response = await _httpPost(
        url,
        headers: {'Content-Type': 'application/json'},
        body: payload,
      ).timeout(const Duration(seconds: 35));

      Map<String, dynamic> data = <String, dynamic>{};
      if (response.body.isNotEmpty) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            data = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (data['accessToken'] != null) {
          setAuthToken(data['accessToken'].toString());
        }
        return {'success': true, 'data': data};
      }

      final serverMsg = (data['message'] ?? 'Registration failed.').toString();
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data['code'] != null) 'code': data['code'].toString(),
        if (data['existingRole'] != null) 'existingRole': data['existingRole'].toString(),
        'message': serverMsg,
      };
    } catch (e) {
      debugPrint('⚠️ Primary Register URL error ($e).');
      // Direct Supabase users.insert fallback removed:
      // Express POST /auth/register enforces bcrypt hashing, duplicate checks, role integrity, and audit rules.
      return {'success': false, 'message': 'Registration error. Please check your phone number and network.'};
    }
  }

  /// Login user via central backend with 24/7 Supabase Auth fallback
  /// Test-only hook so widget tests can exercise login flows without a live backend.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    String? email,
    String? phone,
    String? password,
    String? otp,
    String? role,
  })? debugLoginOverride;

  Future<Map<String, dynamic>> loginUser({
    String? email,
    String? phone,
    String? password,
    String? otp,
    String? code,
    String? role,
  }) async {
    if (debugLoginOverride != null) {
      return debugLoginOverride!(
        email: email,
        phone: phone,
        password: password,
        otp: (otp != null && otp.trim().isNotEmpty) ? otp.trim() : code?.trim(),
        role: role,
      );
    }
    final rawIdentifier = (phone != null && phone.trim().isNotEmpty) ? phone.trim() : (email ?? '').trim();
    String identifier = rawIdentifier;
    if (!rawIdentifier.contains('@') && RegExp(r'^[+\d\s\-()]+$').hasMatch(rawIdentifier)) {
      final digits = rawIdentifier.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length == 14 && digits.startsWith('0091')) {
        identifier = digits.substring(4);
      } else if (digits.length == 13 && digits.startsWith('910')) {
        identifier = digits.substring(3);
      } else if (digits.length == 12 && digits.startsWith('91')) {
        identifier = digits.substring(2);
      } else if (digits.length == 11 && digits.startsWith('0')) {
        identifier = digits.substring(1);
      } else if (digits.isNotEmpty) {
        identifier = digits;
      }
    }

    final otpCode = (otp != null && otp.trim().isNotEmpty) ? otp.trim() : (code ?? '').trim();
    final cleanPassword = (password ?? '').trim();
    final deviceMeta = await SessionService().getDeviceMetadata();

    final payload = jsonEncode({
      'email': identifier,
      'phone': identifier,
      'deviceId': deviceMeta['deviceId'],
      'deviceName': deviceMeta['deviceName'],
      'deviceType': deviceMeta['deviceType'],
      'platform': deviceMeta['platform'],
      if (cleanPassword.isNotEmpty) 'password': cleanPassword,
      if (otpCode.isNotEmpty) 'otp': otpCode,
      if (otpCode.isNotEmpty) 'code': otpCode,
      if (role != null) 'role': role,
    });

    // 1. Supabase Edge Functions Auth API (/auth/login)
    try {
      final url = Uri.parse(ApiConstants.login);
      debugPrint('🌐 Sending Login Request to: $url');
      final response = await _httpPost(
        url,
        headers: {'Content-Type': 'application/json'},
        body: payload,
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode >= 500) {
        throw Exception('Register server unavailable (HTTP ${response.statusCode})');
      }

      final decodedBody = response.body.trim().isNotEmpty ? jsonDecode(response.body) : null;
      final data = decodedBody is Map ? Map<String, dynamic>.from(decodedBody) : <String, dynamic>{};
      if (response.statusCode == 200 && data['success'] == true) {
        if (data['accessToken'] != null) setAuthToken(data['accessToken']);
        return {'success': true, 'data': data};
      } else if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403) {
        return {
          'success': false,
          'code': data['code'],
          'message': data['message'] ?? 'Invalid credentials. User not registered in system.'
        };
      } else {
        throw Exception(data['message'] ?? 'Backend login unavailable (HTTP ${response.statusCode})');
      }
    } catch (e) {
      debugPrint('⚠️ Primary Backend Login Notice ($e). Attempting verified Supabase Cloud Auth fallback...');
      // Only allow verified GoTrue credential sign-in when email + password were provided
      // (Never allow unverified passwordless lookup against public.users)
      final sbClient = SupabaseService.safeClient;
      if (sbClient != null && identifier.contains('@') && cleanPassword.isNotEmpty) {
        try {
          final authRes = await sbClient.auth.signInWithPassword(
            email: identifier,
            password: cleanPassword,
          );
          final sbUser = authRes.user;
          final sbSession = authRes.session;
          if (sbUser != null && sbSession != null && sbSession.accessToken.isNotEmpty) {
            setAuthToken(sbSession.accessToken);
            final meta = sbUser.userMetadata ?? const <String, dynamic>{};
            return {
              'success': true,
              'data': {
                'success': true,
                'accessToken': sbSession.accessToken,
                'refreshToken': sbSession.refreshToken ?? '',
                'user': {
                  'id': sbUser.id,
                  'email': sbUser.email ?? identifier,
                  'name': (meta['name'] ?? '').toString(),
                  'phone': (meta['phone'] ?? '').toString(),
                  'role': (meta['role'] ?? role ?? 'Patient').toString(),
                },
              },
            };
          }
        } catch (sbErr) {
          debugPrint('❌ Verified Supabase Cloud Auth fallback error: $sbErr');
        }
      }
      return {
        'success': false,
        'code': 'LOGIN_UNAVAILABLE',
        'message': 'Unable to complete sign-in right now. Please verify your credentials and network connection.'
      };
    }
  }

  final Map<String, ({String code, DateTime expiresAt, int attempts, bool isAdmin})> _localTestingOtpChallenges = {};

  String _normalizePhoneOrEmailIdentifier(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.contains('@')) return trimmed.toLowerCase();
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 14 && digits.startsWith('0091')) return digits.substring(4);
    if (digits.length == 13 && digits.startsWith('910')) return digits.substring(3);
    if (digits.length == 12 && digits.startsWith('91')) return digits.substring(2);
    if (digits.length == 11 && digits.startsWith('0')) return digits.substring(1);
    if (digits.length > 10) return digits.substring(digits.length - 10);
    return digits;
  }

  Future<Map<String, dynamic>?> _findSupabaseUserByIdentifier(
    String rawId,
    String normId, {
    String? requestedRole,
  }) async {
    final client = SupabaseService.safeClient;
    if (client == null) return null;
    final isEmail = normId.contains('@');
    if (isEmail) {
      return await client.from('users').select(_safeUsersSelectColumns).ilike('email', normId).limit(1).maybeSingle();
    }

    final reqRoleLower = (requestedRole ?? '').trim().toLowerCase();
    final wantClinic = reqRoleLower.contains('clinic');
    final wantDoctor = reqRoleLower.contains('dentist') || reqRoleLower.contains('doctor');
    final wantPatient = reqRoleLower.contains('patient');

    final candidatesById = <String, Map<String, dynamic>>{};
    void addCand(dynamic row) {
      if (row is Map<String, dynamic> && row['id'] != null) {
        candidatesById[row['id'].toString()] = row;
      }
    }

    final last10 = normId.length >= 10 ? normId.substring(normId.length - 10) : normId;
    if (last10.length >= 10) {
      final last4 = last10.substring(last10.length - 4);
      final spacedCandidates = await client.from('users').select(_safeUsersSelectColumns).ilike('phone', '%$last4%').limit(50);
      for (final cand in spacedCandidates) {
        final cDigits = (cand['phone'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
        final c10 = cDigits.length >= 10 ? cDigits.substring(cDigits.length - 10) : cDigits;
        if (c10 == last10) addCand(cand);
      }

      // Also check clinics.phone -> linked Clinic-role user_id so registered clinics are never missed
      try {
        final clinicRows = await client.from('clinics').select('id, user_id, phone').ilike('phone', '%$last4%').limit(25);
        for (final c in clinicRows) {
          final cDigits = (c['phone'] ?? '').toString().replaceAll(RegExp(r'[^0-9]'), '');
          final c10 = cDigits.length >= 10 ? cDigits.substring(cDigits.length - 10) : cDigits;
          final ownerId = (c['user_id'] ?? '').toString().trim();
          if (c10 == last10 && ownerId.isNotEmpty && !candidatesById.containsKey(ownerId)) {
            final owner = await client.from('users').select(_safeUsersSelectColumns).eq('id', ownerId).limit(1).maybeSingle();
            if (owner != null && (owner['role'] ?? '').toString().toLowerCase().contains('clinic')) {
              addCand(owner);
            }
          }
        }
      } catch (_) {}

      // Note: Doctor clinic_phone/personal_phone metadata lookup in `users.device_token` is handled
      // exclusively server-side by Express `/auth/login` (`service_role`), never via client PostgREST.
    } else {
      final exact = await client.from('users').select(_safeUsersSelectColumns).eq('phone', normId).limit(1).maybeSingle();
      if (exact != null) addCand(exact);
      if (candidatesById.isEmpty && rawId != normId) {
        final rawMatch = await client.from('users').select(_safeUsersSelectColumns).eq('phone', rawId).limit(1).maybeSingle();
        if (rawMatch != null) addCand(rawMatch);
      }
    }

    if (candidatesById.isEmpty) return null;
    bool isEmptyPatientStub(Map<String, dynamic> u) {
      final r = (u['role'] ?? '').toString().trim().toLowerCase();
      final n = (u['name'] ?? '').toString().trim().toLowerCase();
      final e = (u['email'] ?? '').toString().trim().toLowerCase();
      return r == 'patient' && (n == 'patient' || n.isEmpty) && e.endsWith('@dentaguru.internal');
    }

    var list = candidatesById.values.toList();
    final nonStubs = list.where((u) => !isEmptyPatientStub(u)).toList();
    if (nonStubs.isNotEmpty) list = nonStubs;
    if (list.length == 1) return list.first;

    if (wantClinic) {
      for (final u in list) {
        if ((u['role'] ?? '').toString().toLowerCase().contains('clinic')) return u;
      }
    } else if (wantDoctor) {
      for (final u in list) {
        final r = (u['role'] ?? '').toString().toLowerCase();
        if (r.contains('dentist') || r.contains('doctor')) return u;
      }
    } else if (wantPatient) {
      for (final u in list) {
        if ((u['role'] ?? '').toString().toLowerCase().contains('patient')) return u;
      }
    }
    return list.first;
  }

  Future<Map<String, dynamic>> _buildDirectSupabaseAuthData(
    Map<String, dynamic> u, {
    required String fallbackIdentifier,
    String? requestedRole,
  }) async {
    final client = SupabaseService.safeClient;
    final userRole = (u['role']?.toString() ?? requestedRole ?? 'Patient').trim();
    final userRoleLower = userRole.toLowerCase();
    final isSubAdminUser = userRoleLower == 'sub-admin' ||
        userRoleLower == 'subadmin' ||
        userRoleLower == 'sub_admin' ||
        userRoleLower == 'coordinator' ||
        userRoleLower == 'district_coordinator';

    Map<String, dynamic> tokenMeta = {};
    if (u['device_token'] != null && u['device_token'].toString().startsWith('{')) {
      try {
        tokenMeta = jsonDecode(u['device_token'].toString());
      } catch (_) {}
    }

    final isMainAdminUser = userRoleLower == 'admin' ||
        userRoleLower == 'primaryadmin' ||
        userRoleLower == 'primary_admin' ||
        userRoleLower == 'superadmin' ||
        userRoleLower == 'super_admin';
    final userStatus = (u['status'] ?? tokenMeta['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
    final isInactiveStatus = userStatus == 'INACTIVE' ||
        userStatus == 'DEACTIVATED' ||
        userStatus == 'SUSPENDED' ||
        userStatus == 'BLOCKED';
    if ((isSubAdminUser || isMainAdminUser) && isInactiveStatus) {
      return {
        'success': false,
        'code': 'ACCOUNT_DEACTIVATED',
        'message': isSubAdminUser
            ? 'Access Denied: Your Coordinator account has been deactivated by the Main Admin. Please contact the administrator.'
            : 'Access Denied: Your Admin account is currently inactive or deactivated.'
      };
    }

    final List<dynamic> userPerms = (u['permissions'] is List && (u['permissions'] as List).isNotEmpty)
        ? u['permissions']
        : (tokenMeta['permissions'] is List ? tokenMeta['permissions'] : []);
    // Direct client reads on sub_admin_permissions and sub_admin_districts are revoked
    // under Migration 09; authoritative Sub-Admin permissions and districts are returned by Express.
    final List<dynamic> assignedDistricts = [];

    final Map<String, dynamic> doctorExtra = {};
    if ((userRoleLower.contains('dentist') || userRoleLower.contains('doctor')) && client != null) {
      try {
        final docRow = await client
            .from('dentists')
            .select('$_safeDentistsSelectColumns, clinics(clinic_name, location)')
            .eq('user_id', u['id'])
            .limit(1)
            .maybeSingle();
        if (docRow != null) {
          doctorExtra['dentistId'] = docRow['id'];
          doctorExtra['userId'] = u['id'];
          doctorExtra['clinicId'] = docRow['clinic_id'];
          doctorExtra['specialty'] = docRow['speciality'] ?? tokenMeta['specialty'] ?? 'General Medicine';
          doctorExtra['qualification'] = docRow['qualifications'] ?? tokenMeta['qualification'];
          doctorExtra['experienceYears'] = docRow['experience_years'] ?? tokenMeta['experienceYears'];
          doctorExtra['licenseNumber'] = docRow['license_number'] ?? tokenMeta['licenseNumber'];
          doctorExtra['availability_status'] = docRow['availability_status'] ?? 'Available';
          final joinedClinicName = (docRow['clinics'] is Map) ? (docRow['clinics'] as Map)['clinic_name'] : null;
          final joinedClinicLoc = (docRow['clinics'] is Map) ? (docRow['clinics'] as Map)['location'] : null;
          final resolvedClinicName = _cleanField(docRow['clinic_name'] ?? joinedClinicName ?? tokenMeta['clinicName']);
          final resolvedClinicAddress = _cleanField(
            docRow['clinic_address'] ?? tokenMeta['clinicAddress'] ?? tokenMeta['address'] ?? joinedClinicLoc,
          );
          if (resolvedClinicName.isNotEmpty) doctorExtra['clinicName'] = resolvedClinicName;
          if (resolvedClinicAddress.isNotEmpty) doctorExtra['clinicAddress'] = resolvedClinicAddress;
          final docCity = _cleanField(docRow['city'] ?? u['city'] ?? tokenMeta['city']);
          final docState = _cleanField(docRow['state'] ?? u['state'] ?? tokenMeta['state']);
          final docPincode = _cleanField(docRow['pincode'] ?? u['pincode'] ?? tokenMeta['pincode']);
          if (docCity.isNotEmpty) doctorExtra['city'] = docCity;
          if (docState.isNotEmpty) doctorExtra['state'] = docState;
          if (docPincode.isNotEmpty) doctorExtra['pincode'] = docPincode;
          if (docRow['latitude'] != null || u['latitude'] != null || tokenMeta['latitude'] != null) {
            doctorExtra['latitude'] = docRow['latitude'] ?? u['latitude'] ?? tokenMeta['latitude'];
          }
          if (docRow['longitude'] != null || u['longitude'] != null || tokenMeta['longitude'] != null) {
            doctorExtra['longitude'] = docRow['longitude'] ?? u['longitude'] ?? tokenMeta['longitude'];
          }
        }
      } catch (_) {}
    }

    final Map<String, dynamic> clinicExtra = {};
    if (userRoleLower.contains('clinic') && client != null) {
      try {
        final clinicRow = await client
            .from('clinics')
            .select(_safeClinicsSelectColumns)
            .eq('user_id', u['id'])
            .limit(1)
            .maybeSingle();
        if (clinicRow != null) {
          final cAddr = _cleanField(
            clinicRow['clinic_address'] ?? tokenMeta['clinicAddress'] ?? tokenMeta['address'] ?? clinicRow['location'],
          );
          clinicExtra['clinicId'] = clinicRow['id'];
          clinicExtra['clinicName'] = clinicRow['clinic_name'] ?? tokenMeta['clinicName'] ?? u['name'];
          clinicExtra['clinicLocation'] = cAddr.isNotEmpty ? cAddr : (clinicRow['location'] ?? '');
          clinicExtra['clinicAddress'] = cAddr;
          final cCity = _cleanField(clinicRow['city'] ?? u['city'] ?? tokenMeta['city']);
          final cState = _cleanField(clinicRow['state'] ?? u['state'] ?? tokenMeta['state']);
          final cPin = _cleanField(clinicRow['pincode'] ?? u['pincode'] ?? tokenMeta['pincode']);
          if (cCity.isNotEmpty) clinicExtra['city'] = cCity;
          if (cState.isNotEmpty) clinicExtra['state'] = cState;
          if (cPin.isNotEmpty) clinicExtra['pincode'] = cPin;
          if (clinicRow['latitude'] != null || u['latitude'] != null || tokenMeta['latitude'] != null) {
            clinicExtra['latitude'] = clinicRow['latitude'] ?? u['latitude'] ?? tokenMeta['latitude'];
          }
          if (clinicRow['longitude'] != null || u['longitude'] != null || tokenMeta['longitude'] != null) {
            clinicExtra['longitude'] = clinicRow['longitude'] ?? u['longitude'] ?? tokenMeta['longitude'];
          }
        }
      } catch (_) {}
    }

    final effectiveRole = userRole.isNotEmpty ? userRole : (requestedRole ?? 'Patient');
    final bool isDirectPatientRole = effectiveRole.toLowerCase() == 'patient';
    List<String> resolveDirectLanguages() {
      const placeholders = {
        '',
        'null',
        'undefined',
        'none',
        'n/a',
        'na',
        'not provided',
        'not specified',
        'language not provided',
        'unknown',
        '-',
      };
      final collected = <String>[];
      void addFrom(dynamic raw) {
        if (raw == null) return;
        if (raw is List) {
          for (final item in raw) {
            addFrom(item);
          }
        } else {
          final s = raw.toString().trim();
          if (s.isEmpty || placeholders.contains(s.toLowerCase())) return;
          for (final part in s.split(RegExp(r'[,;/|]+'))) {
            final clean = part.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (clean.isEmpty || placeholders.contains(clean.toLowerCase())) continue;
            collected.add(clean);
          }
        }
      }

      addFrom(u['languages']);
      if (collected.isEmpty) addFrom(tokenMeta['languages']);
      if (collected.isEmpty) {
        addFrom(
          u['preferred_language'] ??
              u['preferredLanguage'] ??
              tokenMeta['preferredLanguage'] ??
              tokenMeta['preferred_language'],
        );
      }
      final seen = <String>{};
      final unique = <String>[];
      for (final item in collected) {
        if (seen.add(item.toLowerCase())) unique.add(item);
      }
      return unique;
    }

    final directResolvedLanguages = resolveDirectLanguages();
    final directEffectiveLanguages = isDirectPatientRole
        ? directResolvedLanguages
        : (directResolvedLanguages.isNotEmpty ? directResolvedLanguages : <String>['English']);
    final directPreferredLanguage = directEffectiveLanguages.join(', ');

    return {
      'success': true,
      'data': {
        'accessToken': 'sb_direct_${u['id']}',
        'user': {
          'id': u['id'],
          'email': u['email'] ?? '',
          'name': u['name'] ?? (fallbackIdentifier.contains('@') ? fallbackIdentifier.split('@').first : fallbackIdentifier),
          'role': effectiveRole,
          'phone': u['phone'] ?? fallbackIdentifier,
          'status': userStatus,
          'permissions': userPerms,
          'assignedDistricts': assignedDistricts,
          'age': _cleanField(u['age'] ?? tokenMeta['age']),
          'gender': _cleanField(u['gender'] ?? tokenMeta['gender']),
          'bloodGroup': _cleanField(u['blood_group'] ?? u['bloodGroup'] ?? tokenMeta['bloodGroup']),
          'emergencyContact': _cleanField(u['emergency_contact'] ?? u['emergencyContact'] ?? tokenMeta['emergencyContact']),
          'city': _cleanField(u['city'] ?? tokenMeta['city']),
          'pincode': _cleanField(u['pincode'] ?? tokenMeta['pincode']),
          'state': _cleanField(u['state'] ?? tokenMeta['state'] ?? tokenMeta['location']),
          'latitude': u['latitude'] ?? tokenMeta['latitude'],
          'longitude': u['longitude'] ?? tokenMeta['longitude'],
          'languages': directEffectiveLanguages,
          if (isDirectPatientRole) 'preferredLanguage': directPreferredLanguage,
          if (isDirectPatientRole) 'preferred_language': directPreferredLanguage,
          'profilePhoto': u['biometric_token'] ?? tokenMeta['profilePhoto'],
          ...doctorExtra,
          ...clinicExtra,
        }
      }
    };
  }

  bool get _canUseIsolatedTestingOtpFallback {
    if (ApiConstants.isStagingFlavorBuild) {
      return ApiConstants.allowOnScreenOtpDisplay && SupabaseService.safeClient != null;
    }
    if (kReleaseMode ||
        !ApiConstants.allowOnScreenOtpDisplay ||
        !ApiConstants.isUsingNonProductionBackend()) {
      return false;
    }
    if (SupabaseService.safeClient == null) return false;
    try {
      return !ApiConstants.isDeprecatedOrPrivilegedSupabaseConfig(
        url: ApiConstants.supabaseUrl,
        anonKey: ApiConstants.supabaseAnonKey,
      );
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String phone, String email})? debugRequestOtpOverride;

  @visibleForTesting
  static List<Uri> candidateEndpointUrls(String path, {String? baseUrlOverride}) {
    final primary = (baseUrlOverride ?? ApiConstants.baseUrl).trim();
    final candidates = <String>[primary];
    if (!kReleaseMode) {
      if (primary.contains('://localhost:')) {
        candidates.add(primary.replaceFirst('://localhost:', '://127.0.0.1:'));
      } else if (primary.contains('://127.0.0.1:')) {
        candidates.add(primary.replaceFirst('://127.0.0.1:', '://localhost:'));
      }
    }
    return candidates.map((base) => EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('$base$path'))).toList();
  }

  List<Uri> _candidateEndpointUrls(String path) => candidateEndpointUrls(path);

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String phone,
    String email,
    String? stagingOtpKeyOverride,
    String? clientPortal,
  })? debugRequestOtpWithContextOverride;

  /// Request Mobile OTP Code via Real SMS or Staging On-Screen OTP
  Future<Map<String, dynamic>> requestOtp({
    required String phone,
    String email = '',
    String? stagingOtpKeyOverride,
    String? clientPortal,
    http.Client? client,
  }) async {
    if (debugRequestOtpWithContextOverride != null) {
      return debugRequestOtpWithContextOverride!(
        phone: phone,
        email: email,
        stagingOtpKeyOverride: stagingOtpKeyOverride,
        clientPortal: clientPortal,
      );
    }
    if (debugRequestOtpOverride != null) {
      return debugRequestOtpOverride!(phone: phone, email: email);
    }
    final urls = _candidateEndpointUrls('/auth/otp/request');
    Object? lastError;
    int? lastServerStatus;
    String? lastServerMessage;
    for (final url in urls) {
      // Allow at most 1 bounded retry for transient connection drops / 502-504 cold-start responses.
      const int maxAttempts = 2;
      for (int attempt = 1; attempt <= maxAttempts; attempt++) {
        try {
          debugPrint('🌐 Sending requestOtp to: $url (attempt $attempt/$maxAttempts)');

          final String trimmedOverride = (stagingOtpKeyOverride ?? '').trim();
          final String stagingOtpKey = trimmedOverride.isNotEmpty
              ? trimmedOverride
              : ApiConstants.stagingOtpAccessKey;
          final String cleanPortal = (clientPortal ?? '').trim();
          final headers = <String, String>{
            'Content-Type': 'application/json',
            if (stagingOtpKey.isNotEmpty) 'x-staging-otp-key': stagingOtpKey,
            if (cleanPortal.isNotEmpty) 'x-client-portal': cleanPortal,
          };
          final payload = jsonEncode({
            'phone': phone,
            'email': email,
            if (cleanPortal.isNotEmpty) 'portal': cleanPortal,
          });
          final targetUrl = _prepareEdgeUri(url);
          final edgeHeaders = _prepareEdgeHeaders(targetUrl, headers);
          final response = await (client != null
                  ? client.post(targetUrl, headers: edgeHeaders, body: payload)
                  : http.post(targetUrl, headers: edgeHeaders, body: payload))
              .timeout(const Duration(seconds: 40));

          if (response.statusCode >= 500) {
            lastServerStatus = response.statusCode;
            String? parsedServerMsg;
            try {
              final errBody = jsonDecode(response.body);
              if (errBody is Map && errBody['message'] != null) {
                final m = errBody['message'].toString().trim();
                if (m.isNotEmpty) parsedServerMsg = m;
              }
            } catch (_) {}
            lastServerMessage = parsedServerMsg;
            final bool isTransient5xx = response.statusCode == 503;
            if (isTransient5xx && attempt < maxAttempts) {
              await Future<void>.delayed(const Duration(milliseconds: 1200));
              continue;
            }
            // Do not misclassify an explicit HTTP 5xx response as "unable to reach backend"
            return {
              'success': false,
              'status': response.statusCode,
              'errorType': 'server_error',
              'retryable': true,
              'message': parsedServerMsg ??
                  'OTP service is temporarily unavailable (HTTP ${response.statusCode}). Please tap Retry in a moment.',
            };
          }

          final data = jsonDecode(response.body);
          if (response.statusCode == 200 && data['success'] == true) {
            final Map<String, dynamic> parsedMap =
                data is Map<String, dynamic> ? data : Map<String, dynamic>.from(data as Map);
            final bool isOnScreenTestOtp = ApiConstants.shouldDisplayOnScreenOtp(parsedMap);
            final String deliveryMode = parsedMap['deliveryMode']?.toString().trim() ?? '';
            SupabaseService.activeOnScreenTestingMode = isOnScreenTestOtp;
            return {
              'success': true,
              'message': data['message'] ?? 'OTP sent successfully to your mobile number.',
              if (isOnScreenTestOtp && data['otp'] != null) 'otp': data['otp'].toString(),
              if (isOnScreenTestOtp)
                'deliveryMode': 'on_screen'
              else if (deliveryMode.isNotEmpty && deliveryMode != 'on_screen')
                'deliveryMode': deliveryMode,
              'isAdmin': data['isAdmin'] == true,
              if (data['isSubAdmin'] == true) 'isSubAdmin': true,
            };
          } else {
            if (!kReleaseMode &&
                response.statusCode == 403 &&
                data['code'] == 'STAGING_OTP_KEY_REQUIRED' &&
                stagingOtpKey.isEmpty) {
              debugPrint(
                '⚠️ STAGING_OTP_KEY_REQUIRED: STAGING_OTP_ACCESS_KEY dart-define is empty in this build. '
                'Start with .\\scripts\\run_edge_dev.ps1 or --dart-define-from-file=.dart_defines.local.json.',
              );
            }
            return {
              'success': false,
              'status': response.statusCode,
              'errorType': response.statusCode == 429 ? 'rate_limited' : 'client_error',
              'retryable': false,
              if (data['code'] != null) 'code': data['code'],
              if (data['reason'] != null) 'reason': data['reason'],
              if (data['remainingSeconds'] != null) 'remainingSeconds': data['remainingSeconds'],
              if (data['retryAfterSeconds'] != null) 'retryAfterSeconds': data['retryAfterSeconds'],
              'message': data['message'] ?? 'Failed to send OTP SMS. Please check your mobile number.',
              'isAdmin': data['isAdmin'] == true,
              if (data['isSubAdmin'] == true) 'isSubAdmin': true,
            };
          }
        } catch (e) {
          lastError = e;
          debugPrint('⚠️ requestOtp attempt $attempt ($url) error: ${e.runtimeType}');
          break;
        }
      }
    }

    // 24/7 Isolated Testing Supabase Cloud OTP fallback so login never fails when local Express server is stopped
    if (_canUseIsolatedTestingOtpFallback) {
      try {
        final rawId = phone.trim().isNotEmpty ? phone.trim() : email.trim();
        final normKey = _normalizePhoneOrEmailIdentifier(rawId);
        if (normKey.isEmpty) {
          return {'success': false, 'message': 'Valid mobile number or email is required.'};
        }
        final u = await _findSupabaseUserByIdentifier(rawId, normKey);
        final roleLower = (u?['role'] ?? '').toString().trim().toLowerCase();
        Map<String, dynamic> uMeta = {};
        if (u?['device_token'] != null && u!['device_token'].toString().startsWith('{')) {
          try {
            uMeta = jsonDecode(u['device_token'].toString());
          } catch (_) {}
        }
        final statusUpper = (u?['status'] ?? uMeta['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
        final isActiveAccount = statusUpper != 'INACTIVE' &&
            statusUpper != 'DEACTIVATED' &&
            statusUpper != 'SUSPENDED' &&
            statusUpper != 'BLOCKED';
        final isStrictAdmin = isActiveAccount &&
            (roleLower == 'admin' ||
                roleLower == 'primaryadmin' ||
                roleLower == 'primary_admin' ||
                roleLower == 'superadmin' ||
                roleLower == 'super_admin');
        final isSubAdminAccount = isActiveAccount &&
            (roleLower == 'sub-admin' ||
                roleLower == 'subadmin' ||
                roleLower == 'sub_admin' ||
                roleLower == 'coordinator' ||
                roleLower == 'district_coordinator');
        final otpCode = (Random.secure().nextInt(900000) + 100000).toString();
        _localTestingOtpChallenges[normKey] = (
          code: otpCode,
          expiresAt: DateTime.now().add(const Duration(minutes: 5)),
          attempts: 0,
          isAdmin: isStrictAdmin,
        );
        return {
          'success': true,
          'message': 'Verification code ready on screen (testing mode).',
          'otp': otpCode,
          'deliveryMode': 'on_screen',
          'isAdmin': isStrictAdmin,
          if (isSubAdminAccount) 'isSubAdmin': true,
        };
      } catch (sbErr) {
        debugPrint('⚠️ Isolated testing Supabase OTP fallback notice: $sbErr');
      }
    }

    debugPrint('⚠️ requestOtp failed across all candidate URLs: ${lastError?.runtimeType ?? lastServerStatus}');
    final bool isTimeout = lastError is TimeoutException;
    final String errorType = isTimeout
        ? 'timeout'
        : (lastServerStatus != null ? 'server_error' : 'network');
    final String failureMessage = lastServerMessage != null && lastServerMessage.isNotEmpty
        ? lastServerMessage
        : (isTimeout
            ? 'OTP verification service timed out (${ApiConstants.baseUrl}). Please tap Retry in a moment.'
            : 'Unable to reach Supabase OTP service (${ApiConstants.baseUrl}). Please check your internet connection and tap Retry.');
    return {
      'success': false,
      'errorType': errorType,
      'retryable': true,
      if (lastServerStatus != null) 'status': lastServerStatus,
      'message': failureMessage,
    };
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String phone, String email, required String code})? debugVerifyOtpOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String phone,
    String email,
    required String msg91AccessToken,
  })? debugVerifyMsg91AccessTokenOverride;

  String _cleanField(dynamic val) {
    final s = (val ?? '').toString().trim();
    return s.toLowerCase() == 'null' ? '' : s;
  }

  /// Verify 6-Digit Mobile & Email OTP Code (or MSG91 Widget JWT Access Token) via Backend
  Future<Map<String, dynamic>> verifyOtp({
    required String phone,
    String email = '',
    required String code,
    String? role,
    bool autoCreatePatient = false,
    bool forRegistration = false,
    String? msg91AccessToken,
    http.Client? client,
  }) async {
    final cleanMsg91Token = (msg91AccessToken ?? '').trim();
    if (cleanMsg91Token.isNotEmpty && debugVerifyMsg91AccessTokenOverride != null) {
      return debugVerifyMsg91AccessTokenOverride!(
        phone: phone,
        email: email,
        msg91AccessToken: cleanMsg91Token,
      );
    }
    if (debugVerifyOtpOverride != null) {
      return debugVerifyOtpOverride!(phone: phone, email: email, code: code);
    }

    final urls = _candidateEndpointUrls(
      cleanMsg91Token.isNotEmpty ? '/auth/msg91/verify-access-token' : '/auth/otp/verify',
    );
    final deviceMeta = await SessionService().getDeviceMetadata();
    Object? lastError;
    for (final url in urls) {
      try {
        final headers = {
          'Content-Type': 'application/json',
          if (deviceMeta['deviceId'] != null) 'x-device-id': deviceMeta['deviceId']!,
          if (deviceMeta['deviceName'] != null) 'x-device-name': deviceMeta['deviceName']!,
          if (deviceMeta['deviceType'] != null) 'x-device-type': deviceMeta['deviceType']!,
          if (deviceMeta['platform'] != null) 'x-device-platform': deviceMeta['platform']!,
        };
        final payload = jsonEncode({
          'phone': phone,
          'email': email,
          if (code.trim().isNotEmpty) 'code': code.trim(),
          if (cleanMsg91Token.isNotEmpty) 'msg91AccessToken': cleanMsg91Token,
          'deviceId': deviceMeta['deviceId'],
          'deviceName': deviceMeta['deviceName'],
          'deviceType': deviceMeta['deviceType'],
          'platform': deviceMeta['platform'],
          if (role != null && role.trim().isNotEmpty) 'role': role.trim(),
          if (autoCreatePatient) 'autoCreatePatient': true,
          if (forRegistration) 'forRegistration': true,
        });
        final targetUrl = _prepareEdgeUri(url);
        final edgeHeaders = _prepareEdgeHeaders(targetUrl, headers);
        final response = await (client != null
                ? client.post(targetUrl, headers: edgeHeaders, body: payload)
                : http.post(targetUrl, headers: edgeHeaders, body: payload))
            .timeout(const Duration(seconds: 40));

        if (response.statusCode >= 500) {
          String? serverMessage;
          try {
            final errBody = jsonDecode(response.body);
            if (errBody is Map && errBody['message'] != null) {
              serverMessage = errBody['message'].toString().trim();
            }
          } catch (_) {}
          return {
            'success': false,
            'status': response.statusCode,
            'errorType': 'server_error',
            'retryable': true,
            'message': (serverMessage != null && serverMessage.isNotEmpty)
                ? serverMessage
                : 'Verification failed on server (HTTP ${response.statusCode}). Please try again.',
          };
        }

        final data = jsonDecode(response.body);
        if (response.statusCode == 200 && data['success'] == true) {
          if (data['accessToken'] != null && data['accessToken'].toString().trim().isNotEmpty) {
            setAuthToken(data['accessToken'].toString().trim());
          }
          return {
            'success': true,
            'message': data['message'] ?? 'OTP verified successfully.',
            'user': data['user'],
            'accessToken': data['accessToken'],
            'refreshToken': data['refreshToken'],
            if (data['sessionId'] != null) 'sessionId': data['sessionId'],
            if (data['deviceSession'] != null) 'deviceSession': data['deviceSession'],
            if (data['realtimeToken'] != null) 'realtimeToken': data['realtimeToken'],
            if (data['realtimeTokenExpiresAt'] != null)
              'realtimeTokenExpiresAt': data['realtimeTokenExpiresAt'],
            'isAdmin': data['isAdmin'] == true,
            if (data['isSubAdmin'] == true) 'isSubAdmin': true,
            if (data['isNewPatient'] == true) 'isNewPatient': true,
            if (data['accountExists'] != null) 'accountExists': data['accountExists'],
            if (data['isNewUser'] != null) 'isNewUser': data['isNewUser'],
            if (data['verified'] != null) 'verified': data['verified'],
          };
        } else {
          return {
            'success': false,
            'status': response.statusCode,
            'errorType': 'client_error',
            'retryable': false,
            if (data['code'] != null) 'code': data['code'],
            if (data['matchedRole'] != null) 'matchedRole': data['matchedRole'],
            'message': data['message'] ?? 'Invalid or expired OTP code. Please request a new OTP.',
          };
        }
      } catch (e) {
        lastError = e;
        debugPrint('⚠️ verifyOtp attempt ($url) network error: ${e.runtimeType}');
        // Never blindly retry non-idempotent OTP verification after a timeout
        if (e is TimeoutException) {
          break;
        }
      }
    }

    // 24/7 Isolated Testing Supabase Cloud OTP verification fallback (never bypassed when verifying an MSG91 token)
    if (cleanMsg91Token.isEmpty && _canUseIsolatedTestingOtpFallback) {
      final rawId = phone.trim().isNotEmpty ? phone.trim() : email.trim();
      final normKey = _normalizePhoneOrEmailIdentifier(rawId);
      final challenge = _localTestingOtpChallenges[normKey];
      if (challenge != null) {
        if (DateTime.now().isAfter(challenge.expiresAt)) {
          _localTestingOtpChallenges.remove(normKey);
          return {'success': false, 'message': 'OTP expired. Please request a new verification code.'};
        }
        if (challenge.attempts >= 5) {
          _localTestingOtpChallenges.remove(normKey);
          return {'success': false, 'message': 'Too many invalid attempts. Please request a new verification code.'};
        }
        if (challenge.code != code.trim()) {
          _localTestingOtpChallenges[normKey] = (
            code: challenge.code,
            expiresAt: challenge.expiresAt,
            attempts: challenge.attempts + 1,
            isAdmin: challenge.isAdmin,
          );
          return {'success': false, 'message': 'Invalid OTP code. Please check and try again.'};
        }
        _localTestingOtpChallenges.remove(normKey);

        try {
          final u = await _findSupabaseUserByIdentifier(rawId, normKey, requestedRole: role);
          final roleLower = (role ?? '').trim().toLowerCase();
          final isAdminLoginFlow = roleLower == 'admin' ||
              roleLower == 'primaryadmin' ||
              roleLower == 'primary_admin' ||
              roleLower == 'superadmin' ||
              roleLower == 'super_admin' ||
              roleLower == 'sub-admin' ||
              roleLower == 'subadmin' ||
              roleLower == 'sub_admin' ||
              roleLower == 'coordinator' ||
              roleLower == 'district_coordinator';

          if (isAdminLoginFlow) {
            if (u == null) {
              return {
                'success': false,
                'status': 403,
                'code': 'ADMIN_ROLE_REQUIRED',
                'message': 'Unauthorized Admin access. OTP verification alone cannot grant Admin access.',
              };
            }
            final dbRoleLower = (u['role'] ?? '').toString().trim().toLowerCase();
            final isDbMainAdmin = dbRoleLower == 'admin' ||
                dbRoleLower == 'primaryadmin' ||
                dbRoleLower == 'primary_admin' ||
                dbRoleLower == 'superadmin' ||
                dbRoleLower == 'super_admin';
            final isDbSubAdmin = dbRoleLower == 'sub-admin' ||
                dbRoleLower == 'subadmin' ||
                dbRoleLower == 'sub_admin' ||
                dbRoleLower == 'coordinator' ||
                dbRoleLower == 'district_coordinator';
            if (!isDbMainAdmin && !isDbSubAdmin) {
              return {
                'success': false,
                'status': 403,
                'code': 'ADMIN_ROLE_REQUIRED',
                'message': 'Unauthorized Admin access. OTP verification alone cannot grant Admin access.',
              };
            }
          }

          if (u == null &&
              autoCreatePatient &&
              (roleLower.isEmpty || roleLower == 'patient') &&
              RegExp(r'^\d{10}$').hasMatch(normKey)) {
            // Direct Supabase public.users INSERT is revoked under Migration 09;
            // new patient auto-creation requires the authoritative Express /auth/verify-otp endpoint.
            return {
              'success': false,
              'message': 'Unable to create your patient account while the server is unreachable. Please retry in a moment.',
            };
          }
          if (u != null) {
            final authResult = await _buildDirectSupabaseAuthData(
              u,
              fallbackIdentifier: rawId,
              requestedRole: role,
            );
            if (authResult['success'] != true) {
              return {
                'success': false,
                'status': 403,
                'code': authResult['code'],
                'message': authResult['message'] ?? 'Account access denied.',
              };
            }
            final data = authResult['data'] as Map<String, dynamic>;
            if (data['accessToken'] != null) {
              setAuthToken(data['accessToken'].toString());
            }
            final dbRoleLower = (u['role'] ?? '').toString().trim().toLowerCase();
            final isDbMainAdmin = dbRoleLower == 'admin' ||
                dbRoleLower == 'primaryadmin' ||
                dbRoleLower == 'primary_admin' ||
                dbRoleLower == 'superadmin' ||
                dbRoleLower == 'super_admin';
            final isDbSubAdmin = dbRoleLower == 'sub-admin' ||
                dbRoleLower == 'subadmin' ||
                dbRoleLower == 'sub_admin' ||
                dbRoleLower == 'coordinator' ||
                dbRoleLower == 'district_coordinator';
            return {
              'success': true,
              'message': 'OTP verified successfully.',
              'user': data['user'],
              'accessToken': data['accessToken'],
              'isAdmin': isDbMainAdmin || challenge.isAdmin,
              if (isDbSubAdmin) 'isSubAdmin': true,
            };
          }
          return {
            'success': true,
            'message': 'OTP verified successfully.',
            'isAdmin': false,
          };
        } catch (sbErr) {
          debugPrint('⚠️ Isolated testing Supabase OTP verify notice: $sbErr');
        }
      }
    }

    debugPrint('⚠️ verifyOtp failed across all candidate URLs: ${lastError?.runtimeType}');
    final bool isTimeout = lastError is TimeoutException;
    return {
      'success': false,
      'errorType': isTimeout ? 'timeout' : 'network',
      'retryable': true,
      'message': isTimeout
          ? 'OTP verification timed out while waiting for the server. Please tap Verify again or request a new code.'
          : 'Failed to verify OTP code due to a network error. Please check your internet connection and try again.',
    };
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String patientId,
    String? pincode,
    String? age,
    String? gender,
    String? profilePhoto,
    String? name,
    String? city,
    bool completeProfile,
  })? debugUpdatePatientProfileOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>?> Function({String? patientId})?
      debugFetchCurrentPatientProfileOverride;

  @visibleForTesting
  static Map<String, dynamic>? debugLastUpdatePatientProfilePayload;

  /// Fetch authenticated patient profile by JWT / Supabase ID with structured
  /// success/error differentiation so callers never confuse an API/network
  /// failure with a valid completed or empty profile.
  Future<Map<String, dynamic>> fetchCurrentPatientProfileDetailed({
    String? patientId,
    http.Client? client,
  }) async {
    if (debugFetchCurrentPatientProfileOverride != null) {
      try {
        final mocked =
            await debugFetchCurrentPatientProfileOverride!(patientId: patientId);
        if (mocked == null) {
          return {
            'ok': true,
            'user': null,
            'mockNoRemoteData': true,
          };
        }
        if (mocked['_error'] == true) {
          return {
            'ok': false,
            'error': mocked['message']?.toString() ??
                'Unable to verify your registration status. Please try again.',
          };
        }
        return {
          'ok': true,
          'user': Map<String, dynamic>.from(mocked),
        };
      } catch (e) {
        return {
          'ok': false,
          'error': e.toString().replaceFirst('Exception: ', ''),
        };
      }
    }

    String? lastError;
    int? lastStatusCode;
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/auth/patient/profile'),
      );
      final response = await (client != null
              ? client.get(url, headers: _headersWithUser(patientId))
              : _httpGet(url, headers: _headersWithUser(patientId)))
          .timeout(const Duration(seconds: 35));
      lastStatusCode = response.statusCode;
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['success'] == true && data['user'] is Map) {
          return {
            'ok': true,
            'statusCode': 200,
            'user': Map<String, dynamic>.from(data['user'] as Map),
          };
        }
        lastError = (data is Map ? data['message']?.toString() : null) ??
            'Unexpected profile response from server.';
      } else {
        try {
          final errBody = response.body.isNotEmpty
              ? jsonDecode(response.body)
              : null;
          if (errBody is Map && errBody['message'] != null) {
            lastError = errBody['message'].toString();
          }
        } catch (_) {}
        lastError ??= 'Profile verification failed (HTTP ${response.statusCode}).';
      }
    } catch (e) {
      lastError = 'Unable to reach server to verify registration status.';
    }

    final targetId =
        (patientId ?? SessionService().currentSession?.userId ?? '').trim();
    if (targetId.isNotEmpty) {
      try {
        final sbClient = SupabaseService.safeClient;
        if (sbClient != null) {
          final row = await sbClient
              .from('users')
              .select(_safeUsersSelectColumns)
              .eq('id', targetId)
              .maybeSingle();
          if (row != null) {
            final built = await _buildDirectSupabaseAuthData(
              row,
              fallbackIdentifier: _cleanField(row['phone']),
            );
            final user =
                (built['data'] is Map) ? (built['data'] as Map)['user'] : null;
            if (user is Map) {
              return {
                'ok': true,
                'statusCode': 200,
                'user': Map<String, dynamic>.from(user),
              };
            }
          }
        }
      } catch (_) {}
    }

    return {
      'ok': false,
      if (lastStatusCode != null) 'statusCode': lastStatusCode,
      'error': lastError.trim().isNotEmpty
          ? lastError
          : 'Unable to verify your registration status. Please check your connection and retry.',
    };
  }

  /// Fetch authenticated patient profile by JWT / Supabase ID
  Future<Map<String, dynamic>?> fetchCurrentPatientProfile({
    String? patientId,
    http.Client? client,
  }) async {
    final res = await fetchCurrentPatientProfileDetailed(
      patientId: patientId,
      client: client,
    );
    if (res['ok'] == true && res['user'] is Map) {
      return Map<String, dynamic>.from(res['user'] as Map);
    }
    return null;
  }

  /// Update authenticated Patient profile in-place against existing user ID (no duplicates).
  /// Uploads a profile photo to the existing `dentaguru-storage` Supabase bucket
  /// (`avatars/<userId>/...`) via the authenticated `/functions/v1/upload` Edge Function
  /// with a direct Supabase Storage fallback. Returns `{ success, url, key, message }`.
  bool get hasUpdatePatientProfileTestOverride =>
      debugUpdatePatientProfileOverride != null;

  Future<Map<String, dynamic>> uploadProfilePhotoToStorage({
    required Uint8List bytes,
    String filename = 'profile_photo.jpg',
    String folder = 'avatars',
    http.Client? client,
  }) async {
    if (bytes.isEmpty) {
      return {'success': false, 'message': 'Selected image is empty.'};
    }
    if (bytes.length > 5 * 1024 * 1024) {
      return {
        'success': false,
        'message': 'Profile photo exceeds the 5 MB limit. Please choose a smaller image.',
      };
    }

    String mime = 'image/jpeg';
    String ext = 'jpg';
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      mime = 'image/png';
      ext = 'png';
    } else if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      mime = 'image/webp';
      ext = 'webp';
    }
    final cleanName = filename
        .replaceAll(RegExp(r'\.[^.]+$'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeFileName = '${cleanName.isNotEmpty ? cleanName : 'profile_photo'}.$ext';

    // 1. Primary: authenticated Edge Function POST /functions/v1/upload
    try {
      final token = currentToken;
      if (token != null && token.isNotEmpty && !token.startsWith('sb_direct_')) {
        final uploadUri = _prepareEdgeUri(Uri.parse(ApiConstants.upload));
        final request = http.MultipartRequest('POST', uploadUri);
        final edgeHeaders = _prepareEdgeHeaders(uploadUri, {'Authorization': 'Bearer $token'});
        if (edgeHeaders != null) {
          request.headers.addAll(edgeHeaders);
        }
        request.fields['folder'] = folder;
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: safeFileName,
            contentType: http.MediaType.parse(mime),
          ),
        );
        final streamedResponse = await (client != null
                ? client.send(request)
                : request.send())
            .timeout(const Duration(seconds: 35));
        final response = await http.Response.fromStream(streamedResponse);
        final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
        if ((response.statusCode == 200 || response.statusCode == 201) &&
            decoded is Map &&
            decoded['success'] == true) {
          final url = (decoded['url'] ?? '').toString().trim();
          final key = (decoded['key'] ?? '').toString().trim();
          if (url.isNotEmpty) {
            return {
              'success': true,
              'url': url,
              'key': key,
              'provider': 'supabase',
            };
          }
        }
        if (decoded is Map && decoded['message'] != null) {
          debugPrint('uploadProfilePhotoToStorage Edge notice: ${decoded['message']}');
        }
      }
    } catch (e) {
      debugPrint('uploadProfilePhotoToStorage Edge fallback notice: $e');
    }

    // 2. Fallback: direct upload to existing public `dentaguru-storage` bucket
    final sb = SupabaseService.safeClient;
    if (sb != null) {
      try {
        final rawUid = (sb.auth.currentUser?.id ?? SessionService().currentSession?.userId ?? 'patient')
            .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
        final safeUid = rawUid.isNotEmpty ? rawUid : 'patient';
        final path = '$folder/$safeUid/${DateTime.now().millisecondsSinceEpoch}_$safeFileName';
        await sb.storage.from('dentaguru-storage').uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: mime, upsert: true),
            );
        final publicUrl = sb.storage.from('dentaguru-storage').getPublicUrl(path).trim();
        if (publicUrl.isNotEmpty) {
          return {
            'success': true,
            'url': publicUrl,
            'key': path,
            'provider': 'supabase',
          };
        }
      } catch (sbErr) {
        debugPrint('uploadProfilePhotoToStorage Supabase Storage fallback notice: $sbErr');
      }
    }

    return {
      'success': false,
      'message': 'Could not upload profile photo to Supabase Storage. Please try again.',
    };
  }

  Future<Map<String, dynamic>> updatePatientProfileApi({
    required String patientId,
    String? pincode,
    String? age,
    String? gender,
    String? profilePhoto,
    bool removeProfilePhoto = false,
    String? name,
    String? email,
    String? city,
    String? address,
    String? state,
    String? district,
    String? districtId,
    String? bloodGroup,
    String? emergencyContact,
    List<String>? languages,
    String? preferredLanguage,
    bool completeProfile = true,
    http.Client? client,
  }) async {
    final payloadMap = <String, dynamic>{
      if (pincode != null) 'pincode': pincode.trim(),
      if (age != null) 'age': age.trim(),
      if (gender != null) 'gender': gender.trim(),
      if (removeProfilePhoto) 'removeProfilePhoto': true,
      if (removeProfilePhoto) 'profilePhoto': '',
      if (!removeProfilePhoto && profilePhoto != null && profilePhoto.trim().isNotEmpty)
        'profilePhoto': profilePhoto.trim(),
      if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      if (city != null) 'city': city.trim(),
      if (address != null) 'address': address.trim(),
      if (state != null) 'state': state.trim(),
      if (district != null) 'district': district.trim(),
      if (districtId != null) 'districtId': districtId.trim(),
      if (districtId != null) 'district_id': districtId.trim(),
      if (bloodGroup != null) 'bloodGroup': bloodGroup.trim(),
      if (emergencyContact != null) 'emergencyContact': emergencyContact.trim(),
      if (languages != null) 'languages': languages,
      if (preferredLanguage != null) 'preferredLanguage': preferredLanguage.trim(),
      if (preferredLanguage != null) 'preferred_language': preferredLanguage.trim(),
      'completeProfile': completeProfile,
    };
    debugLastUpdatePatientProfilePayload = Map<String, dynamic>.from(payloadMap);

    if (debugUpdatePatientProfileOverride != null) {
      return debugUpdatePatientProfileOverride!(
        patientId: patientId,
        pincode: pincode,
        age: age,
        gender: gender,
        profilePhoto: profilePhoto,
        name: name,
        city: city,
        completeProfile: completeProfile,
      );
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/patient/profile'));
      final response = await (client != null
              ? client.put(url, headers: _headersWithUser(patientId), body: jsonEncode(payloadMap))
              : _httpPut(url, headers: _headersWithUser(patientId), body: jsonEncode(payloadMap)))
          .timeout(const Duration(seconds: 35));
      dynamic decoded;
      try {
        decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      } catch (_) {}
      final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if (response.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'message': data['message'] ?? 'Profile updated successfully.',
          'user': data['user'],
        };
      }
      return {
        'success': false,
        'status': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Unable to save patient profile (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('⚠️ updatePatientProfileApi HTTP notice ($e).');
    }

    // Direct Supabase users.update / users.device_token fallback removed:
    // Express PUT /auth/patient/profile is the authoritative persistence path.
    return {'success': false, 'message': 'Unable to save patient profile right now. Please try again.'};
  }

  /// Request Forgot Password OTP
  Future<Map<String, dynamic>> forgotPassword({required String email, String? phone}) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/forgot-password'));
      final String stagingOtpKey = ApiConstants.stagingOtpAccessKey;
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (stagingOtpKey.isNotEmpty) 'x-staging-otp-key': stagingOtpKey,
      };
      final response = await _httpPost(
        url,
        headers: headers,
        body: jsonEncode({'email': email, if (phone != null) 'phone': phone}),
      ).timeout(const Duration(seconds: 35));

      final data = jsonDecode(response.body);
      final Map<String, dynamic> parsedMap =
          data is Map<String, dynamic> ? data : Map<String, dynamic>.from(data as Map);
      final bool isOnScreenTestOtp = ApiConstants.shouldDisplayOnScreenOtp(parsedMap);
      SupabaseService.activeOnScreenTestingMode = isOnScreenTestOtp;
      return {
        'success': response.statusCode == 200,
        'message': data['message'] ?? 'Password reset code sent.',
        if (isOnScreenTestOtp && data['otp'] != null) 'otp': data['otp'].toString(),
        if (isOnScreenTestOtp) 'deliveryMode': 'on_screen',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to request password reset OTP.'};
    }
  }

  /// Confirm OTP & Reset Password in Supabase DB
  Future<Map<String, dynamic>> resetPassword({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/reset-password'));
      final response = await _httpPost(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email, 'code': code, 'newPassword': newPassword}),
      ).timeout(const Duration(seconds: 35));

      final data = jsonDecode(response.body);
      return {'success': response.statusCode == 200, 'message': data['message'] ?? 'Password reset successful.'};
    } catch (e) {
      return {'success': false, 'message': 'Failed to reset password. Please check your OTP code.'};
    }
  }

  bool _lastFetchDentistsSucceeded = false;
  bool get lastFetchDentistsSucceeded => _lastFetchDentistsSucceeded;

  int _lastFetchDentistsTotal = 0;
  int get lastFetchDentistsTotal => _lastFetchDentistsTotal;

  bool _lastFetchDentistsHasMore = false;
  bool get lastFetchDentistsHasMore => _lastFetchDentistsHasMore;

  int _lastFetchDentistsPage = 1;
  int get lastFetchDentistsPage => _lastFetchDentistsPage;

  List<String> _lastAvailableDoctorLanguages = const [];
  List<String> get lastAvailableDoctorLanguages => _lastAvailableDoctorLanguages;

  static Future<List<dynamic>> Function({
    String? state,
    String? city,
    String? pincode,
    String? specialty,
    String? availability,
    String? language,
    List<String>? languages,
    String? search,
    bool includeUnavailable,
  })? debugFetchDentistsOverride;

  /// Fetch live dentists directory with explicit status metadata so callers can distinguish
  /// authoritative Express responses from non-authoritative fallbacks or transient failures
  /// without racing on shared singleton state.
  Future<Map<String, dynamic>> fetchDentistsWithStatus({
    String? state,
    String? city,
    String? pincode,
    String? specialty,
    String? availability,
    String? consultationMode,
    String? date,
    String? timeSlot,
    String? language,
    List<String>? languages,
    String? search,
    double? patientLat,
    double? patientLng,
    int? page,
    int? limit,
    bool includeUnavailable = false,
  }) async {
    _lastFetchDentistsSucceeded = false;
    _lastFetchDentistsTotal = 0;
    _lastFetchDentistsHasMore = false;
    _lastFetchDentistsPage = page ?? 1;
    final override = debugFetchDentistsOverride;
    if (override != null) {
      _lastFetchDentistsSucceeded = true;
      final res = await override(
        state: state,
        city: city,
        pincode: pincode,
        specialty: specialty,
        availability: availability,
        language: language,
        languages: languages,
        search: search,
        includeUnavailable: includeUnavailable,
      );
      _lastFetchDentistsTotal = res.length;
      _lastFetchDentistsHasMore = false;
      return {
        'success': true,
        'isAuthoritative': true,
        'fromFallback': false,
        'dentists': res,
        'total': res.length,
        'hasMore': false,
        'page': page ?? 1,
        'availableLanguages': _lastAvailableDoctorLanguages,
      };
    }
    final selectedLangs = <String>[
      if (languages != null)
        ...languages.map((l) => l.trim()).where((l) => l.isNotEmpty && l.toLowerCase() != 'any language'),
      if (language != null && language.trim().isNotEmpty && language.trim().toLowerCase() != 'any language')
        ...language.split(',').map((l) => l.trim()).where((l) => l.isNotEmpty && l.toLowerCase() != 'any language'),
    ];

    // 1. Express backend API first (authoritative eligibility, availability, registered-phone search, language, date/slot & pagination filtering)
    String? expressErrorMessage;
    try {
      final params = <String, String>{};
      if (state != null && state.trim().isNotEmpty) params['state'] = state.trim();
      if (city != null && city.trim().isNotEmpty) params['city'] = city.trim();
      if (pincode != null && pincode.trim().isNotEmpty) params['pincode'] = pincode.trim();
      if (specialty != null && specialty.trim().isNotEmpty && specialty.trim().toLowerCase() != 'all' && specialty.trim().toLowerCase() != 'all specialties') {
        params['specialty'] = specialty.trim();
      }
      if (availability != null && availability.trim().isNotEmpty) params['availability'] = availability.trim();
      if (consultationMode != null &&
          consultationMode.trim().isNotEmpty &&
          consultationMode.trim().toLowerCase() != 'all') {
        params['consultationMode'] = consultationMode.trim();
      }
      if (date != null && date.trim().isNotEmpty) params['date'] = date.trim();
      if (timeSlot != null &&
          timeSlot.trim().isNotEmpty &&
          timeSlot.trim().toLowerCase() != 'any slot') {
        params['timeSlot'] = timeSlot.trim();
      }
      if (search != null && search.trim().isNotEmpty) params['search'] = search.trim();
      if (selectedLangs.isNotEmpty) {
        params['languages'] = selectedLangs.join(',');
      }
      if (patientLat != null && patientLng != null) {
        params['patientLat'] = patientLat.toString();
        params['patientLng'] = patientLng.toString();
      }
      if (page != null && page > 0) params['page'] = page.toString();
      if (limit != null && limit > 0) params['limit'] = limit.toString();
      if (includeUnavailable) params['includeUnavailable'] = 'true';

      Future<({List<dynamic> list, ApiPaginationMeta? meta, Map<String, dynamic> rawData, int statusCode})> fetchDentistPage(int targetPage) async {
        final pageParams = <String, String>{
          ...params,
          if (targetPage > 1 || page != null) 'page': targetPage.toString(),
          if (limit != null && limit > 0) 'limit': limit.toString(),
        };
        final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/dentists')).replace(queryParameters: pageParams.isNotEmpty ? pageParams : null);
        final response = await _httpGet(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (list: <dynamic>[], meta: null, rawData: <String, dynamic>{}, statusCode: response.statusCode);
        }
        final decoded = jsonDecode(response.body);
        final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
        final rawList = data['dentists'] ?? data['doctors'] ?? const [];
        final parsed = rawList is List ? List<dynamic>.from(rawList) : <dynamic>[];
        ApiPaginationMeta? meta;
        if (data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('dentists', data['pagination']);
        } else if (data['hasMore'] == true || data['total'] != null) {
          meta = ApiPaginationMeta.fromJson({
            'page': data['page'] ?? targetPage,
            'limit': data['limit'] ?? (limit ?? 50),
            'total': data['total'] ?? parsed.length,
            'hasMore': data['hasMore'] == true,
          });
          _recordPagination('dentists', {
            'page': meta.page,
            'limit': meta.limit,
            'total': meta.total,
            'totalPages': meta.totalPages,
            'hasMore': meta.hasMore,
          });
        }
        return (list: parsed, meta: meta, rawData: data, statusCode: 200);
      }

      final firstPage = await fetchDentistPage(page ?? 1);
      if (firstPage.statusCode == 200) {
        final data = firstPage.rawData;
        final availLangs = data['availableLanguages'];
        final resolvedLangs = availLangs is List
            ? deduplicateLanguages(availLangs)
            : _lastAvailableDoctorLanguages;
        if (availLangs is List) {
          _lastAvailableDoctorLanguages = resolvedLangs;
        }
        final List<dynamic> parsedList = (page != null && page > 0)
            ? firstPage.list
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: firstPage.list,
                firstPageMeta: firstPage.meta,
                idOf: (d) => d is Map ? (d['id'] ?? d['_id'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final next = await fetchDentistPage(nextPage);
                  return (items: next.list, meta: next.meta);
                },
              );
        final latestMeta = getLastPagination('dentists');
        final parsedTotal = latestMeta?.total ?? int.tryParse((data['total'] ?? parsedList.length).toString()) ?? parsedList.length;
        final parsedHasMore = (page != null && page > 0)
            ? (data['hasMore'] == true)
            : (latestMeta?.hasMore == true);
        final parsedPage = (page != null && page > 0)
            ? (int.tryParse((data['page'] ?? page).toString()) ?? page)
            : (latestMeta?.page ?? 1);
        _lastFetchDentistsSucceeded = true;
        _lastFetchDentistsTotal = parsedTotal;
        _lastFetchDentistsHasMore = parsedHasMore;
        _lastFetchDentistsPage = parsedPage;
        return {
          'success': true,
          'isAuthoritative': true,
          'fromFallback': false,
          'dentists': parsedList,
          'total': parsedTotal,
          'hasMore': parsedHasMore,
          'page': parsedPage,
          'availableLanguages': resolvedLangs,
        };
      }
      expressErrorMessage = 'Unable to reach search service right now (HTTP ${firstPage.statusCode}).';
    } catch (e) {
      debugPrint('Fetch dentists API notice: $e');
      expressErrorMessage = 'Unable to reach search service right now.';
    }

    final bool isPhoneSearch = search != null &&
        search.trim().isNotEmpty &&
        DoctorSearchHelper.normalizePhoneQuery(search.trim()) != null;

    // 2. Direct Supabase fallback (when Express is unreachable) — explicit public-safe column projection (HIGH-5 RLS compatible)
    try {
      final client = Supabase.instance.client;
      const safeDentistCols = 'id, user_id, clinic_id, speciality, qualifications, experience_years, bio, languages, availability_status, clinic_phone, city, district, state, pincode, verification_status, verified, status, rating, total_reviews, online_consultation_enabled, in_person_consultation_enabled, created_at, updated_at';
      const safeClinicCols = 'id, user_id, clinic_name, location, clinic_address, city, district, state, pincode, latitude, longitude, phone, services, verification_status, verified, cover_image_url, created_at';
      var query = client.from('dentists').select('$safeDentistCols, users!user_id($_safeUsersJoinColumns), clinics!clinic_id($safeClinicCols)');
      if (state != null && state.trim().isNotEmpty) query = query.ilike('state', '%${state.trim()}%');
      if (city != null && city.trim().isNotEmpty) query = query.ilike('city', '%${city.trim()}%');
      if (pincode != null && pincode.trim().isNotEmpty) query = query.ilike('pincode', '%${pincode.trim()}%');

      final res = await query.order('created_at', ascending: false);
      if (res.isNotEmpty) {
        final seenIds = <String>{};
        Iterable<dynamic> filtered = res.where((d) {
          final id = (d['id'] ?? '').toString().trim();
          if (id.isNotEmpty && !seenIds.add(id)) return false;
          final u = d['users'] is Map ? d['users'] as Map : const {};
          if (d['is_deleted'] == true || u['is_deleted'] == true) return false;
          final accStatus = (d['account_status'] ?? d['status'] ?? u['account_status'] ?? u['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
          if (accStatus == 'DELETED' || accStatus == 'PERMANENTLY_DELETED' || accStatus == 'SUSPENDED') return false;
          final vStatus = (d['verification_status'] ?? d['verificationStatus'] ?? '').toString().trim().toUpperCase();
          // Only publicly eligible Admin-approved doctors
          return vStatus == 'VERIFIED' || vStatus == 'APPROVED';
        });
        if (!includeUnavailable) {
          filtered = filtered.where((d) {
            final s = (d['availability_status'] ?? d['status'] ?? 'Available').toString().trim().toLowerCase();
            return s != 'unavailable' && s != 'offline' && s != 'inactive' && s != 'on leave' && s != 'off' && s != 'suspended';
          });
        }
        if (specialty != null &&
            specialty.trim().isNotEmpty &&
            specialty.trim().toLowerCase() != 'all' &&
            specialty.trim().toLowerCase() != 'all specialties') {
          filtered = filtered.where((d) {
            final docSpec = (d['speciality'] ?? d['specialty'] ?? 'General Medicine').toString();
            return MedicalSpecialtyModel.matchesSpecialtyFilter(docSpec, specialty.trim());
          });
        }
        if (search != null && search.trim().isNotEmpty) {
          filtered = filtered.where((d) => DoctorSearchHelper.matchesRawDoctorMap(d, search));
        }
        if (selectedLangs.isNotEmpty) {
          filtered = filtered.where((d) {
            final userObj = d['users'] is Map ? d['users'] as Map : const {};
            final docLangs = extractDoctorLanguagesFromRaw(
              d is Map ? d : const {},
              userObj,
            );
            return doctorLanguagesMatch(docLangs, selectedLangs);
          });
        }
        final fullList = List<dynamic>.from(filtered);
        if (isPhoneSearch && fullList.isEmpty) {
          return {
            'success': false,
            'isAuthoritative': false,
            'fromFallback': true,
            'dentists': const <dynamic>[],
            'total': 0,
            'hasMore': false,
            'page': page ?? 1,
            'message': expressErrorMessage,
          };
        }
        _lastFetchDentistsSucceeded = true;
        _lastFetchDentistsTotal = fullList.length;
        if (limit != null && limit > 0) {
          final safePage = (page != null && page > 0) ? page : 1;
          final start = (safePage - 1) * limit;
          final paged = start < fullList.length
              ? fullList.sublist(start, (start + limit).clamp(0, fullList.length))
              : <dynamic>[];
          _lastFetchDentistsHasMore = (start + paged.length) < fullList.length;
          _lastFetchDentistsPage = safePage;
          return {
            'success': true,
            'isAuthoritative': !isPhoneSearch,
            'fromFallback': true,
            'dentists': paged,
            'total': fullList.length,
            'hasMore': _lastFetchDentistsHasMore,
            'page': safePage,
          };
        }
        _lastFetchDentistsHasMore = false;
        return {
          'success': true,
          'isAuthoritative': !isPhoneSearch,
          'fromFallback': true,
          'dentists': fullList,
          'total': fullList.length,
          'hasMore': false,
          'page': page ?? 1,
        };
      }
    } catch (e) {
      debugPrint('Supabase direct fetch dentists notice: $e');
    }
    return {
      'success': false,
      'isAuthoritative': false,
      'fromFallback': true,
      'dentists': const <dynamic>[],
      'total': 0,
      'hasMore': false,
      'page': page ?? 1,
      'message': expressErrorMessage,
    };
  }

  /// Fetch live dentists directory via Express Backend API first (enforces availability ON/OFF,
  /// Admin approval, date/slot availability, consultation mode, India-wide location & pagination)
  /// with direct Supabase fallback when Express is unreachable.
  Future<List<dynamic>> fetchDentists({
    String? state,
    String? city,
    String? pincode,
    String? specialty,
    String? availability,
    String? consultationMode,
    String? date,
    String? timeSlot,
    String? language,
    List<String>? languages,
    String? search,
    double? patientLat,
    double? patientLng,
    int? page,
    int? limit,
    bool includeUnavailable = false,
  }) async {
    final res = await fetchDentistsWithStatus(
      state: state,
      city: city,
      pincode: pincode,
      specialty: specialty,
      availability: availability,
      consultationMode: consultationMode,
      date: date,
      timeSlot: timeSlot,
      language: language,
      languages: languages,
      search: search,
      patientLat: patientLat,
      patientLng: patientLng,
      page: page,
      limit: limit,
      includeUnavailable: includeUnavailable,
    );
    return List<dynamic>.from((res['dentists'] as List?) ?? const []);
  }

  @visibleForTesting
  static Future<List<dynamic>> Function()? debugFetchAdminDentistsOverride;

  /// Strictly authenticated Admin / Sub-Admin doctors directory fetch.
  /// - Calls `GET /api/v1/admin/dentists` (never silently downgrades to Patient public filters).
  /// - Automatically refreshes an expired access token via refresh token on 401/403 and retries once.
  /// - When Express is unreachable (network/cold-start error ONLY), falls back to direct Supabase
  ///   while preserving ALL Doctor & Dentist records across Approved, Pending Verification, Rejected,
  ///   Resubmitted, and Certificate Not Uploaded statuses.
  Future<List<dynamic>> fetchAdminDentists() async {
    _lastFetchDentistsSucceeded = false;
    _lastFetchDentistsTotal = 0;
    _lastFetchDentistsHasMore = false;
    _lastFetchDentistsPage = 1;

    final override = debugFetchAdminDentistsOverride;
    if (override != null) {
      final res = await override();
      _lastFetchDentistsSucceeded = true;
      _lastFetchDentistsTotal = res.length;
      return res;
    }

    Future<http.Response> issueAdminRequest({int page = 1, int limit = 50}) {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/dentists')).replace(
        queryParameters: {
          'includeUnavailable': 'true',
          'page': '$page',
          'limit': '$limit',
        },
      );
      return http
          .get(
            uri,
            headers: {
              ..._headers,
              'Cache-Control': 'no-cache, no-store',
              'Pragma': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 35));
    }

    try {
      var response = await issueAdminRequest(page: 1, limit: 50);
      if (response.statusCode == 401 || response.statusCode == 403) {
        final refreshed = await SessionService().ensureAuthenticatedSession(forceRefresh: true);
        if (refreshed != null && refreshed.token.trim().isNotEmpty) {
          response = await issueAdminRequest(page: 1, limit: 50);
        }
      }
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final availLangs = data['availableLanguages'];
        if (availLangs is List) {
          _lastAvailableDoctorLanguages = deduplicateLanguages(availLangs);
        }
        final list = data['dentists'] ?? data['doctors'] ?? [];
        if (list is List) {
          final rawMeta = data['pagination'] is Map
              ? Map<String, dynamic>.from(data['pagination'] as Map)
              : <String, dynamic>{
                  'page': 1,
                  'limit': 50,
                  'total': data['total'] ?? list.length,
                  'hasMore': data['hasMore'] == true,
                };
          final firstMeta = ApiPaginationMeta.fromJson(rawMeta);
          final allItems = await fetchRemainingPaginatedPages<dynamic>(
            firstPageItems: list,
            firstPageMeta: firstMeta,
            idOf: (d) => d is Map ? (d['id'] ?? d['_id'] ?? d['userId'] ?? d['user_id'] ?? '').toString() : '',
            fetchPage: (nextPage) async {
              final nextRes = await issueAdminRequest(page: nextPage, limit: firstMeta.limit);
              if (nextRes.statusCode != 200) {
                return (items: <dynamic>[], meta: null);
              }
              final nextData = jsonDecode(nextRes.body);
              final nextList = nextData is Map ? (nextData['dentists'] ?? nextData['doctors'] ?? const []) : const [];
              final nextMetaMap = nextData is Map && nextData['pagination'] is Map
                  ? Map<String, dynamic>.from(nextData['pagination'] as Map)
                  : <String, dynamic>{
                      'page': nextPage,
                      'limit': firstMeta.limit,
                      'total': nextData is Map ? (nextData['total'] ?? 0) : 0,
                      'hasMore': nextData is Map && nextData['hasMore'] == true,
                    };
              return (
                items: nextList is List ? List<dynamic>.from(nextList) : <dynamic>[],
                meta: ApiPaginationMeta.fromJson(nextMetaMap),
              );
            },
          );
          _lastFetchDentistsSucceeded = true;
          _lastFetchDentistsTotal = firstMeta.total > 0 ? firstMeta.total : allItems.length;
          _lastFetchDentistsHasMore = false;
          return allItems;
        }
      }
      // If server explicitly rejected auth after retry, do NOT fall back to a filtered public query
      if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('⚠️ Admin dentists fetch rejected with HTTP ${response.statusCode} after token refresh.');
        return [];
      }
    } catch (e) {
      debugPrint('Fetch admin dentists API notice: $e');
    }

    // Direct Supabase Admin fallback ONLY when Express is unreachable — NEVER applies Patient public filter!
    try {
      final client = Supabase.instance.client;
      final res = await client
          .from('dentists')
          .select('$_safeDentistsSelectColumns, users!user_id($_safeUsersJoinColumns), clinics!clinic_id($_safeClinicsSelectColumns)')
          .order('created_at', ascending: false);

      final seenIds = <String>{};
      final seenUserIds = <String>{};
      final seenEmails = <String>{};
      final List<dynamic> combined = [];

      for (final d in res) {
        final id = (d['id'] ?? '').toString().trim();
        final u = d['users'] is Map ? d['users'] as Map : const {};
        if (d['is_deleted'] == true || u['is_deleted'] == true) continue;
        final accStatus = (d['account_status'] ?? u['account_status'] ?? 'ACTIVE').toString().trim().toUpperCase();
        if (accStatus == 'DELETED' || accStatus == 'PERMANENTLY_DELETED') continue;
        final uid = (d['user_id'] ?? u['id'] ?? '').toString().trim();
        final emailLower = (u['email'] ?? d['email'] ?? '').toString().trim().toLowerCase();
        if (id.isNotEmpty && !seenIds.add(id)) continue;
        if (uid.isNotEmpty) seenUserIds.add(uid);
        if (emailLower.isNotEmpty) seenEmails.add(emailLower);
        combined.add(d);
      }

      // Also merge Doctor / Dentist users who do not yet have a dentists row (preserving ALL verification statuses)
      try {
        final docUsers = await client
            .from('users')
            .select(_safeUsersSelectColumns)
            .inFilter('role', ['DOCTOR', 'Doctor', 'doctor', 'Dentist', 'DENTIST', 'dentist'])
            .order('created_at', ascending: false);
        for (final u in docUsers) {
          if (u['is_deleted'] == true) continue;
          final accStatus = (u['account_status'] ?? 'ACTIVE').toString().trim().toUpperCase();
          if (accStatus == 'DELETED' || accStatus == 'PERMANENTLY_DELETED') continue;
          final uid = (u['id'] ?? '').toString().trim();
          final emailLower = (u['email'] ?? '').toString().trim().toLowerCase();
          if (uid.isNotEmpty && seenUserIds.contains(uid)) continue;
          if (emailLower.isNotEmpty && seenEmails.contains(emailLower)) continue;
          if (uid.isNotEmpty) seenUserIds.add(uid);
          if (emailLower.isNotEmpty) seenEmails.add(emailLower);
          combined.add({
            'id': uid,
            'user_id': uid,
            'name': u['name'] ?? 'Doctor',
            'email': u['email'] ?? '',
            'phone': u['phone'] ?? '',
            'role': u['role'] ?? 'DOCTOR',
            'speciality': u['specialty'] ?? 'General Medicine',
            'clinic_name': u['clinic_name'] ?? '',
            'city': u['city'] ?? '',
            'state': u['state'] ?? '',
            'pincode': u['pincode'] ?? '',
            'availability_status': 'Available',
            'verification_status': u['verification_status'] ?? 'PENDING_VERIFICATION',
            'created_at': u['created_at'],
            'users': u,
          });
        }
      } catch (_) {}

      _lastFetchDentistsSucceeded = true;
      _lastFetchDentistsTotal = combined.length;
      return combined;
    } catch (e) {
      debugPrint('Supabase direct admin fetch dentists notice: $e');
    }
    return [];
  }

  @visibleForTesting
  static Future<List<String>> Function({bool includeUnavailable})? debugFetchDoctorLanguagesOverride;

  /// Fetch distinct languages spoken by registered doctors from the backend/database.
  Future<List<String>> fetchAvailableDoctorLanguages({bool includeUnavailable = false}) async {
    if (debugFetchDoctorLanguagesOverride != null) {
      return debugFetchDoctorLanguagesOverride!(includeUnavailable: includeUnavailable);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctors/languages')).replace(
        queryParameters: includeUnavailable ? {'includeUnavailable': 'true'} : null,
      );
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data['languages'];
        if (list is List) {
          return deduplicateLanguages(list);
        }
      }
    } catch (e) {
      debugPrint('Fetch doctor languages API notice: $e');
    }

    // Fallback: extract distinct languages from direct Supabase query
    try {
      final client = Supabase.instance.client;
      final res = await client.from('dentists').select('languages, availability_status');
      final List<String> extracted = [];
      for (final row in res) {
        final status = (row['availability_status'] ?? 'Available').toString().trim().toLowerCase();
        if (!includeUnavailable &&
            (status == 'unavailable' || status == 'offline' || status == 'inactive' || status == 'on leave' || status == 'off' || status == 'suspended')) {
          continue;
        }
        final userObj = row['users'] is Map ? row['users'] as Map : const {};
        extracted.addAll(extractDoctorLanguagesFromRaw(row, userObj));
      }
      return deduplicateLanguages(extracted);
    } catch (e) {
      debugPrint('Supabase direct fetch doctor languages notice: $e');
    }
    return [];
  }

  /// Fetch a single doctor profile by ID (enforces backend availability visibility for patients)
  Future<Map<String, dynamic>> fetchDoctorById(String doctorId) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctors/$doctorId'));
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'isAvailable': data['isAvailable'] ?? true,
          'availability_status': data['availability_status'] ?? 'Available',
          'doctor': data['doctor'],
        };
      }
      if (response.statusCode == 403 && data['unavailable'] == true) {
        return {
          'success': false,
          'unavailable': true,
          'isAvailable': false,
          'message': data['message'] ?? 'Doctor is currently unavailable.',
        };
      }
      return {
        'success': false,
        'status': response.statusCode,
        'message': data['message'] ?? 'Unable to load doctor profile.',
      };
    } catch (e) {
      debugPrint('fetchDoctorById notice: $e');
      return {
        'success': false,
        'networkError': true,
        'message': 'Unable to verify doctor profile.',
      };
    }
  }

  /// Test hook for stubbing doctor availability toggles in headless widget tests.
  static Future<Map<String, dynamic>> Function(
    String doctorId,
    bool isAvailable, {
    String? statusOverride,
  })? debugUpdateDoctorAvailabilityOverride;

  /// Toggle Doctor Availability ON/OFF or 5-state presence ('Online', 'Offline', 'Available', 'Busy', 'Unavailable')
  Future<Map<String, dynamic>> updateDoctorAvailability(
    String doctorId,
    bool isAvailable, {
    String? statusOverride,
  }) async {
    final override = debugUpdateDoctorAvailabilityOverride;
    if (override != null) {
      return override(doctorId, isAvailable, statusOverride: statusOverride);
    }
    final statusStr = (statusOverride != null && statusOverride.trim().isNotEmpty)
        ? statusOverride.trim()
        : (isAvailable ? 'Available' : 'Unavailable');
    final bodyJson = jsonEncode({
      'isAvailable': isAvailable,
      'availability_status': statusStr,
      'status': statusStr,
      if (statusOverride != null && statusOverride.trim().isNotEmpty)
        'onlineStatus': statusOverride.trim(),
    });

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctors/$doctorId/availability'));
      http.Response response;
      try {
        response = await http.patch(
          uri,
          headers: _headers,
          body: bodyJson,
        ).timeout(const Duration(seconds: 35));
      } catch (_) {
        response = await http.put(
          uri,
          headers: _headers,
          body: bodyJson,
        ).timeout(const Duration(seconds: 35));
      }
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return {
          'success': true,
          'isAvailable': data['isAvailable'] ?? isAvailable,
          'availability_status': data['availability_status'] ?? statusStr,
          'message': data['message'] ?? (isAvailable ? 'Availability turned ON.' : 'Availability turned OFF.'),
          'doctor': data['doctor'],
        };
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Failed to update availability status.',
      };
    } catch (e) {
      debugPrint('Express updateDoctorAvailability notice: $e');
    }

    // Fallback to direct Supabase only if Express is unreachable
    try {
      final client = Supabase.instance.client;
      await client
          .from('dentists')
          .update({'availability_status': statusStr, 'updated_at': DateTime.now().toIso8601String()})
          .or('id.eq.$doctorId,user_id.eq.$doctorId');
      return {
        'success': true,
        'isAvailable': isAvailable,
        'availability_status': statusStr,
        'message': isAvailable ? 'Availability turned ON.' : 'Availability turned OFF.',
      };
    } catch (e) {
      debugPrint('Supabase direct updateDoctorAvailability notice: $e');
      return {
        'success': false,
        'message': 'Unable to update availability. Please check your connection.',
      };
    }
  }

  @visibleForTesting
  static Future<List<String>?> Function({required String patientId})? debugFetchMyDoctorsOverride;

  @visibleForTesting
  static Future<bool> Function({required String patientId, required String doctorId})? debugAddMyDoctorOverride;

  @visibleForTesting
  static Future<bool> Function({required String patientId, required String doctorId})? debugRemoveMyDoctorOverride;

  /// 4b. Fetch patient's saved "My Favourite Doctors" list (authoritative).
  /// Returns:
  /// Fetches `{ 'doctorIds': List<String>?, 'doctors': List<Map<String, dynamic>> }` for the authenticated patient.
  Future<Map<String, dynamic>> fetchMyDoctorsWithProfilesAuthoritative({required String patientId}) async {
    final cleanPId = patientId.trim();
    if (cleanPId.isEmpty) {
      return {'doctorIds': <String>[], 'doctors': <Map<String, dynamic>>[]};
    }

    if (debugFetchMyDoctorsOverride != null) {
      final overrideIds = await debugFetchMyDoctorsOverride!(patientId: cleanPId);
      return {'doctorIds': overrideIds, 'doctors': <Map<String, dynamic>>[]};
    }

    // 1. Authenticated Backend / Edge API first (enforces JWT req.user.id ownership)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-doctors'));
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data is Map ? (data['doctorIds'] ?? []) : [];
        final ids = list is List
            ? list.map((id) => id.toString().trim()).where((id) => id.isNotEmpty).toSet().toList()
            : <String>[];
        final rawDocs = data is Map ? (data['doctors'] ?? []) : [];
        final docs = rawDocs is List
            ? rawDocs.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : <Map<String, dynamic>>[];
        return {'doctorIds': ids, 'doctors': docs};
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('Fetch My Doctors rejected (${response.statusCode}): unauthorized patient scope');
        return {'doctorIds': <String>[], 'doctors': <Map<String, dynamic>>[]};
      }
    } catch (e) {
      debugPrint('Fetch My Doctors API error (falling back to Supabase): $e');
    }

    // 2. Direct Supabase Query fallback (24/7 Resilience)
    try {
      final client = SupabaseService.safeClient;
      if (client != null) {
        final res = await client
            .from('patient_doctors')
            .select('doctor_id')
            .eq('patient_id', cleanPId);
        final ids = (res as List)
            .map((r) => r['doctor_id']?.toString().trim() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
        return {'doctorIds': ids, 'doctors': <Map<String, dynamic>>[]};
      }
    } catch (e) {
      debugPrint('Supabase direct fetchMyDoctors notice: $e');
    }

    return {'doctorIds': null, 'doctors': <Map<String, dynamic>>[]};
  }

  /// - `List<String>` (including `[]`) when the authenticated Express backend or Supabase confirms the list.
  /// - `null` ONLY when both Express API and Supabase Cloud fail/unreachable.
  Future<List<String>?> fetchMyDoctorsAuthoritative({required String patientId}) async {
    final result = await fetchMyDoctorsWithProfilesAuthoritative(patientId: patientId);
    final ids = result['doctorIds'];
    if (ids == null) return null;
    return List<String>.from(ids as List);
  }

  /// Convenience wrapper returning non-null list for callers expecting `List<String>`.
  Future<List<String>> fetchMyDoctors({required String patientId}) async {
    return (await fetchMyDoctorsAuthoritative(patientId: patientId)) ?? <String>[];
  }

  /// 4c. Add a doctor to the authenticated patient's "My Favourite Doctors" list
  Future<bool> addDoctorToMyDoctors({required String patientId, required String doctorId}) async {
    final cleanPId = patientId.trim();
    final cleanDId = doctorId.trim();
    if (cleanPId.isEmpty || cleanDId.isEmpty) return false;

    if (debugAddMyDoctorOverride != null) {
      return debugAddMyDoctorOverride!(patientId: cleanPId, doctorId: cleanDId);
    }

    // 1. Authenticated Express Backend API first (enforces JWT req.user.id ownership)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-doctors'));
      final response = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode({'doctorId': cleanDId}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return true;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return false;
      }
    } catch (e) {
      debugPrint('Add My Doctors API error: $e');
    }
    return false;
  }

  /// 4d. Remove a doctor from the authenticated patient's "My Favourite Doctors" list
  Future<bool> removeDoctorFromMyDoctors({required String patientId, required String doctorId}) async {
    final cleanPId = patientId.trim();
    final cleanDId = doctorId.trim();
    if (cleanPId.isEmpty || cleanDId.isEmpty) return false;

    if (debugRemoveMyDoctorOverride != null) {
      return debugRemoveMyDoctorOverride!(patientId: cleanPId, doctorId: cleanDId);
    }

    // 1. Authenticated Express Backend API first (enforces JWT req.user.id ownership)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-doctors/${Uri.encodeComponent(cleanDId)}'));
      final response = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        return true;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return false;
      }
    } catch (e) {
      debugPrint('Remove My Doctors API error: $e');
    }
    return false;
  }

  @visibleForTesting
  static Future<List<String>?> Function({required String patientId})? debugFetchMyClinicsOverride;

  @visibleForTesting
  static Future<bool> Function({required String patientId, required String clinicId})? debugAddMyClinicOverride;

  @visibleForTesting
  static Future<bool> Function({required String patientId, required String clinicId})? debugRemoveMyClinicOverride;

  /// 4e. Fetch authenticated patient's saved "My Favourite Clinics" list (authoritative).
  /// Returns `List<String>` (including `[]`) on success, or `null` only if both Express API and Supabase fail.
  Future<List<String>?> fetchMyFavouriteClinicsAuthoritative({required String patientId}) async {
    final cleanPId = patientId.trim();
    if (cleanPId.isEmpty) return <String>[];

    if (debugFetchMyClinicsOverride != null) {
      return debugFetchMyClinicsOverride!(patientId: cleanPId);
    }

    // 1. Authenticated Express Backend API first (enforces JWT req.user.id ownership)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-clinics'));
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data is Map ? (data['clinicIds'] ?? []) : [];
        if (list is List) {
          return list
              .map((id) => id.toString().trim())
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList();
        }
        return <String>[];
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('Fetch My Favourite Clinics rejected (${response.statusCode}): unauthorized patient scope');
        return <String>[];
      }
    } catch (e) {
      debugPrint('Fetch My Favourite Clinics API error (falling back to Supabase): $e');
    }

    // 2. Direct Supabase fallback (patient_clinics table only; never query users.device_token)
    try {
      final client = SupabaseService.safeClient;
      if (client != null) {
        final res = await client
            .from('patient_clinics')
            .select('clinic_id')
            .eq('patient_id', cleanPId);
        return (res as List)
            .map((r) => r['clinic_id']?.toString().trim() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
      }
    } catch (e) {
      debugPrint('Supabase direct fetchMyFavouriteClinics notice: $e');
    }

    return null;
  }

  Future<List<String>> fetchMyFavouriteClinics({required String patientId}) async {
    return (await fetchMyFavouriteClinicsAuthoritative(patientId: patientId)) ?? <String>[];
  }

  /// 4f. Add a clinic to the authenticated patient's "My Favourite Clinics" list
  Future<bool> addClinicToMyFavourites({required String patientId, required String clinicId}) async {
    final cleanPId = patientId.trim();
    final cleanCId = clinicId.trim();
    if (cleanPId.isEmpty || cleanCId.isEmpty) return false;

    if (debugAddMyClinicOverride != null) {
      return debugAddMyClinicOverride!(patientId: cleanPId, clinicId: cleanCId);
    }

    // 1. Authenticated Express Backend API first
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-clinics'));
      final response = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode({'clinicId': cleanCId}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return true;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return false;
      }
    } catch (e) {
      debugPrint('Add My Favourite Clinic API error: $e');
    }
    return false;
  }

  /// 4g. Remove a clinic from the authenticated patient's "My Favourite Clinics" list (association only)
  Future<bool> removeClinicFromMyFavourites({required String patientId, required String clinicId}) async {
    final cleanPId = patientId.trim();
    final cleanCId = clinicId.trim();
    if (cleanPId.isEmpty || cleanCId.isEmpty) return false;

    if (debugRemoveMyClinicOverride != null) {
      return debugRemoveMyClinicOverride!(patientId: cleanPId, clinicId: cleanCId);
    }

    // 1. Authenticated Express Backend API first
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/my-clinics/${Uri.encodeComponent(cleanCId)}'));
      final response = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        return true;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return false;
      }
    } catch (e) {
      debugPrint('Remove My Favourite Clinic API error: $e');
    }
    return false;
  }

  /// Permanently delete the currently authenticated user's own account (Patient, Doctor, or Clinic)
  /// and cascade-purge all linked referrals, appointments, notifications, and profile rows.
  Future<Map<String, dynamic>> deleteMyAccount() async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/delete-account'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.delete(url, headers: _headersWithUser())
              : http.delete(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode == 200 || response.statusCode == 204) {
        return {'success': true, ...data};
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message']?.toString() ?? 'Failed to delete account.',
      };
    } catch (e) {
      debugPrint('deleteMyAccount API error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Delete a doctor / dentist permanently via authoritative Express Backend API
  Future<bool> deleteDoctor(String doctorId) async {
    if (doctorId.trim().isEmpty) return false;
    final cleanId = doctorId.trim();

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/dentists/$cleanId'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.delete(url, headers: _headersWithUser())
              : http.delete(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 204) return true;
    } catch (e) {
      debugPrint('deleteDoctor API error: $e');
    }

    // Direct Supabase fallback & false-success return removed:
    // Express DELETE /dentists/:id runs full RBAC & FK-safe cascade purge.
    return false;
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String patientId)?
      debugDeleteAdminPatientOverride;

  /// Main Admin: Safely deactivate (or purge if zero clinical data) a patient account
  Future<Map<String, dynamic>> deleteAdminPatient(String patientId) async {
    final cleanId = patientId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Patient ID is required.'};
    }
    if (debugDeleteAdminPatientOverride != null) {
      return debugDeleteAdminPatientOverride!(cleanId);
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/patients/$cleanId'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.delete(url, headers: _headersWithUser())
              : http.delete(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode == 200 && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'code': data['code']?.toString(),
        'message': data['message']?.toString() ?? 'Failed to remove patient from directory.',
      };
    } catch (e) {
      debugPrint('deleteAdminPatient API error: $e');
      return {'success': false, 'message': 'Network error removing patient: $e'};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(
    String doctorId, {
    required String status,
    String? reason,
  })? debugUpdateAdminDoctorStatusOverride;

  /// Main Admin: Activate, Deactivate, or Suspend a Doctor account without bypassing verification
  Future<Map<String, dynamic>> updateAdminDoctorStatus(
    String doctorId, {
    required String status,
    String? reason,
  }) async {
    final cleanId = doctorId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Doctor ID is required.'};
    }
    if (debugUpdateAdminDoctorStatusOverride != null) {
      return debugUpdateAdminDoctorStatusOverride!(cleanId, status: status, reason: reason);
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/doctors/$cleanId/status'));
      final payload = jsonEncode({
        'status': status.trim().toUpperCase(),
        if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.patch(url, headers: _headersWithUser(), body: payload)
              : http.patch(url, headers: _headersWithUser(), body: payload))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode == 200 && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'code': data['code']?.toString(),
        'message': data['message']?.toString() ?? 'Failed to update doctor account status.',
      };
    } catch (e) {
      debugPrint('updateAdminDoctorStatus API error: $e');
      return {'success': false, 'message': 'Network error updating doctor status: $e'};
    }
  }

  /// Delete a clinic permanently via authoritative Express Backend API
  Future<bool> deleteClinic(String clinicId) async {
    if (clinicId.trim().isEmpty) return false;
    final cleanId = clinicId.trim();

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanId'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.delete(url, headers: _headersWithUser())
              : http.delete(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 204) return true;
    } catch (e) {
      debugPrint('deleteClinic API error: $e');
    }

    // Direct Supabase fallback & false-success return removed:
    // Express DELETE /clinics/:id runs full RBAC & FK-safe cascade purge.
    return false;
  }

  /// Delete a problem request via Supabase Edge Function (role-aware endpoint)
  Future<bool> deleteProblemRequest(String id) async {
    if (id.trim().isEmpty) return false;
    final cleanId = id.trim();
    final roleLower = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    final isPatient = roleLower == 'patient';
    final path = isPatient
        ? '${ApiConstants.baseUrl}/patient/problem-requests/$cleanId'
        : '${ApiConstants.baseUrl}/admin/problem-requests/$cleanId';

    try {
      final url = Uri.parse(path);
      final response = await _httpDelete(url, headers: _headers)
          .timeout(const Duration(seconds: 35));
      return response.statusCode == 200 || response.statusCode == 204;
    } catch (e) {
      debugPrint('deleteProblemRequest API error: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<List<dynamic>> Function(String clinicId, {bool includeUnavailable})?
      debugFetchClinicDentistsOverride;

  bool _lastFetchClinicDentistsSucceeded = false;
  bool get lastFetchClinicDentistsSucceeded => _lastFetchClinicDentistsSucceeded;

  /// Fetch doctors registered under a specific clinic (Admin / Clinic directory inspection)
  Future<List<dynamic>> fetchClinicDentists(String clinicId, {bool includeUnavailable = true}) async {
    _lastFetchClinicDentistsSucceeded = false;
    final cleanClinicId = clinicId.trim();
    if (cleanClinicId.isEmpty) return [];

    final override = debugFetchClinicDentistsOverride;
    if (override != null) {
      final result = await override(
        cleanClinicId,
        includeUnavailable: includeUnavailable,
      );
      _lastFetchClinicDentistsSucceeded = true;
      return result;
    }

    // 1. Authoritative Express API (/clinics/:clinicId/doctors)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanClinicId/doctors')).replace(
        queryParameters: {'includeUnavailable': includeUnavailable ? 'true' : 'false'},
      );
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data['dentists'] ?? data['doctors'] ?? [];
        if (list is List) {
          _lastFetchClinicDentistsSucceeded = true;
          return list;
        }
      }
    } catch (e) {
      debugPrint('Fetch clinic dentists API notice: $e');
    }

    // 2. Direct Supabase fallback when Express is unreachable
    try {
      final res = await Supabase.instance.client
          .from('dentists')
          .select('$_safeDentistsSelectColumns, users!user_id($_safeUsersJoinColumns), clinics!clinic_id($_safeClinicsSelectColumns)')
          .eq('clinic_id', cleanClinicId)
          .order('created_at', ascending: false);
      _lastFetchClinicDentistsSucceeded = true;
      return List<dynamic>.from(res);
    } catch (e) {
      debugPrint('Supabase direct fetch clinic dentists notice: $e');
    }
    return [];
  }

  @visibleForTesting
  static Future<List<dynamic>> Function()? debugFetchClinicsOverride;

  bool _lastFetchClinicsSucceeded = false;
  bool get lastFetchClinicsSucceeded => _lastFetchClinicsSucceeded;

  /// Fetch live clinics directory from Supabase via configured Backend API
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? search, String? city, String? pincode})?
      debugFetchClinicsFilteredOverride;

  /// Fetch clinics filtered by search (name, clinic mobile number, address, pincode), city, or pincode,
  /// returning `{success, isAuthoritative, clinics, message}` so callers distinguish empty `[]` from errors.
  Future<Map<String, dynamic>> fetchClinicsFilteredWithResult({
    String? search,
    String? city,
    String? pincode,
  }) async {
    if (debugFetchClinicsFilteredOverride != null) {
      return debugFetchClinicsFilteredOverride!(
        search: search,
        city: city,
        pincode: pincode,
      );
    }
    try {
      final queryParams = <String, String>{};
      if (search != null && search.trim().isNotEmpty) {
        queryParams['search'] = search.trim();
      }
      if (city != null && city.trim().isNotEmpty) {
        queryParams['city'] = city.trim();
      }
      if (pincode != null && pincode.trim().isNotEmpty) {
        queryParams['pincode'] = pincode.trim();
      }
      final uri = Uri.parse(ApiConstants.clinics).replace(
        queryParameters: queryParams.isNotEmpty ? queryParams : null,
      );
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data is Map && data['clinics'] is List ? data['clinics'] as List : const [];
        return {
          'success': true,
          'isAuthoritative': true,
          'clinics': List<dynamic>.from(list),
        };
      }
      return {
        'success': false,
        'isAuthoritative': false,
        'clinics': const <dynamic>[],
        'message': 'Clinic search failed (${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('Fetch filtered clinics API notice: $e');
      return {
        'success': false,
        'isAuthoritative': false,
        'clinics': const <dynamic>[],
        'message': 'Unable to reach search service right now.',
      };
    }
  }

  Future<List<dynamic>> fetchClinics({
    http.Client? client,
    int? page,
    int? limit,
  }) async {
    _lastFetchClinicsSucceeded = false;
    if (debugFetchClinicsOverride != null) {
      _lastFetchClinicsSucceeded = true;
      return debugFetchClinicsOverride!();
    }
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta})> loadPage(int targetPage) async {
        final baseUri = Uri.parse(ApiConstants.clinics);
        final includeQuery = targetPage > 1 || (page != null && page > 0) || (limit != null && limit > 0);
        final qp = <String, String>{
          ...baseUri.queryParameters,
          if (includeQuery) 'page': '$targetPage',
          if (includeQuery) 'limit': '${limit != null && limit > 0 ? limit : 50}',
        };
        final url = qp.isEmpty ? baseUri : baseUri.replace(queryParameters: qp);
        final response = client != null
            ? await client.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35))
            : await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          ApiPaginationMeta? meta;
          if (data is Map && data['pagination'] is Map) {
            meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
            _recordPagination('clinics', data['pagination']);
          }
          _lastFetchClinicsSucceeded = true;
          final raw = data is Map ? (data['clinics'] ?? const []) : const [];
          return (items: raw is List ? List<dynamic>.from(raw) : <dynamic>[], meta: meta);
        }
        return (items: <dynamic>[], meta: null);
      }

      if (page != null && page > 0) {
        final single = await loadPage(page);
        if (_lastFetchClinicsSucceeded) return single.items;
      } else {
        final first = await loadPage(1);
        if (_lastFetchClinicsSucceeded) {
          return await fetchRemainingPaginatedPages<dynamic>(
            firstPageItems: first.items,
            firstPageMeta: first.meta,
            idOf: (c) => c is Map ? (c['id'] ?? c['_id'] ?? '').toString() : '',
            fetchPage: loadPage,
          );
        }
      }
    } catch (e) {
      debugPrint('Fetch clinics error: $e');
    }

    if (client == null) {
      try {
        const safeClinicCols = 'id, user_id, clinic_name, location, clinic_address, city, district, state, pincode, latitude, longitude, phone, services, verification_status, verified, cover_image_url, created_at';
        final res = await Supabase.instance.client
            .from('clinics')
            .select('$safeClinicCols, users(id, name, email, phone)')
            .order('created_at', ascending: false);
        _lastFetchClinicsSucceeded = true;
        return List<dynamic>.from(res);
      } catch (e) {
        debugPrint('Fetch clinics Supabase fallback notice: $e');
      }
    }
    return [];
  }

  /// Create/Register a new clinic in Supabase via Backend API
  Future<Map<String, dynamic>> createClinicProfile({
    required String clinicName,
    required String location,
    String pincode = '',
    List<String>? services,
    List<Map<String, dynamic>>? pricing,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse(ApiConstants.clinics));
      final response = await http.post(
        url,
        headers: _headers,
        body: jsonEncode({
          'clinicName': clinicName,
          'location': location,
          if (pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
          if (services != null) 'services': services,
          if (pricing != null) 'pricing': pricing,
        }),
      ).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true, 'clinic': data['clinic'], 'message': data['message']};
      } else {
        return {'success': false, 'message': data['message'] ?? 'Failed to create clinic.'};
      }
    } catch (e) {
      debugPrint('Create clinic error: $e');
      return {'success': false, 'message': 'Failed to connect to backend server.'};
    }
  }

  /// Create a new appointment in Supabase (supports mandatory lockId & releasedSlotId)
  Future<Map<String, dynamic>> createAppointment({
    required String patientId,
    String dentistId = '',
    String clinicId = '',
    String? requestId,
    required String date,
    required String timeSlot,
    required String treatment,
    String? consultationMode,
    String? lockId,
    String? releasedSlotId,
    bool requireLock = false,
  }) async {
    try {
      final url = Uri.parse(ApiConstants.appointments);
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode({
          'patientId': patientId,
          'dentistId': dentistId,
          'clinicId': clinicId,
          if (requestId != null && requestId.trim().isNotEmpty) 'requestId': requestId.trim(),
          'date': date,
          'timeSlot': timeSlot,
          'treatment': treatment,
          if (consultationMode != null && consultationMode.trim().isNotEmpty)
            'consultationMode': consultationMode.trim(),
          if (lockId != null && lockId.trim().isNotEmpty) 'lockId': lockId.trim(),
          if (releasedSlotId != null && releasedSlotId.trim().isNotEmpty)
            'releasedSlotId': releasedSlotId.trim(),
          if (requireLock) 'requireLock': true,
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      final resData = decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if ((response.statusCode == 200 || response.statusCode == 201) &&
          resData['success'] != false) {
        AnalyticsService.logAppointmentBooking(
          doctorId: dentistId,
          serviceName: treatment,
          clinicId: clinicId,
        );
        resData['success'] = true;
        return resData;
      }
      return {
        ...resData,
        'success': false,
        'statusCode': response.statusCode,
        'message': resData['message']?.toString() ??
            'Failed to create appointment (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('Create appointment API error: $e');
      // Direct Supabase appointments/notifications INSERT fallback removed:
      // Migration 09 restricts client writes; Express POST /appointments enforces slot locks & notifications.
      return {
        'success': false,
        'message': 'Unable to create appointment right now. Please check your connection and try again.',
      };
    }
  }

  /// Test-only hook so widget tests can supply patient/doctor appointment rows without a backend.
  @visibleForTesting
  static Future<List<dynamic>> Function({String? patientId, String? dentistId})? debugFetchAppointmentsOverride;

  @visibleForTesting
  static Future<List<dynamic>> Function({String? clinicId})? debugFetchClinicAppointmentsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? patientId, String? dentistId})?
      debugFetchAppointmentsWithStatusOverride;

  /// Fetch live appointments from Express backend first (enriched with selectedDoctor, patient, clinic),
  /// returning both `success` and `appointments` so callers distinguish empty `[]` from errors.
  Future<Map<String, dynamic>> fetchAppointmentsWithStatus({
    String? patientId,
    String? dentistId,
    String? clinicId,
    int? page,
    int? limit,
  }) async {
    if (debugFetchAppointmentsWithStatusOverride != null &&
        (clinicId == null || clinicId.isEmpty)) {
      return debugFetchAppointmentsWithStatusOverride!(
        patientId: patientId,
        dentistId: dentistId,
      );
    }
    if (clinicId != null && clinicId.isNotEmpty && debugFetchClinicAppointmentsOverride != null) {
      final list = await debugFetchClinicAppointmentsOverride!(clinicId: clinicId);
      return {'success': true, 'appointments': list};
    }
    final override = debugFetchAppointmentsOverride;
    if (override != null && (clinicId == null || clinicId.isEmpty)) {
      final list = await override(patientId: patientId, dentistId: dentistId);
      return {'success': true, 'appointments': list};
    }

    final currentUserId = SupabaseService.safeCurrentUser?.id;

    // 1. Primary Express backend API first (resolves dentistId, patientId & clinicId + returns enriched metadata)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode})> loadApptPage(int targetPage) async {
        final uri = Uri.parse(ApiConstants.appointments).replace(queryParameters: {
          if (patientId != null && patientId.isNotEmpty) 'patientId': patientId,
          if (dentistId != null && dentistId.isNotEmpty) 'dentistId': dentistId,
          if (clinicId != null && clinicId.isNotEmpty) 'clinicId': clinicId,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await _httpGet(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('appointments', data['pagination']);
        }
        final list = data is Map ? (data['appointments'] ?? const []) : const [];
        return (
          items: list is List ? List<dynamic>.from(list) : <dynamic>[],
          meta: meta,
          statusCode: 200,
        );
      }

      final first = await loadApptPage(page ?? 1);
      if (first.statusCode == 200) {
        final allItems = (page != null && page > 0)
            ? first.items
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: first.items,
                firstPageMeta: first.meta,
                idOf: (a) => a is Map ? (a['id'] ?? a['_id'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final r = await loadApptPage(nextPage);
                  return (items: r.items, meta: r.meta);
                },
              );
        return {
          'success': true,
          'appointments': allItems,
        };
      }
      if (first.statusCode == 401 || first.statusCode == 403) {
        return {'success': false, 'statusCode': first.statusCode, 'appointments': <dynamic>[]};
      }
    } catch (e) {
      debugPrint('Express fetch appointments notice: $e');
    }

    // 2. Direct 24/7 Supabase Cloud Fallback (only if Express backend is unreachable)
    try {
      final client = Supabase.instance.client;
      var query = client.from('appointments').select(
        '*, patient:users!patient_id(id, name, email, phone, city, pincode, age, gender), '
        'dentist:dentists!dentist_id(id, user_id, clinic_id, speciality, qualifications, experience_years, availability_status, users(id, name, phone, email), clinics(id, clinic_name, location)), '
        'clinic:clinics!clinic_id(id, clinic_name, location)',
      );
      if (clinicId != null && clinicId.isNotEmpty) {
        String resolvedClinicTableId = clinicId;
        try {
          final cRow = await client
              .from('clinics')
              .select('id')
              .or('id.eq.$clinicId,user_id.eq.$clinicId')
              .limit(1)
              .maybeSingle();
          if (cRow != null && cRow['id'] != null) {
            resolvedClinicTableId = cRow['id'].toString();
          }
        } catch (_) {}
        query = query.eq('clinic_id', resolvedClinicTableId);
      } else if (dentistId != null && dentistId.isNotEmpty) {
        String resolvedDentistTableId = dentistId;
        try {
          final docRow = await client
              .from('dentists')
              .select('id, user_id')
              .or('id.eq.$dentistId,user_id.eq.$dentistId')
              .maybeSingle();
          if (docRow != null && docRow['id'] != null) {
            resolvedDentistTableId = docRow['id'].toString();
          }
        } catch (_) {}
        if (resolvedDentistTableId != dentistId) {
          query = query.or('dentist_id.eq.$resolvedDentistTableId,dentist_id.eq.$dentistId');
        } else {
          query = query.eq('dentist_id', dentistId);
        }
      } else if (patientId != null && patientId.isNotEmpty) {
        query = query.eq('patient_id', patientId);
      } else if (currentUserId != null && currentUserId.isNotEmpty) {
        query = query.eq('patient_id', currentUserId);
      } else {
        return {'success': false, 'appointments': <dynamic>[]};
      }
      final res = await query.order('created_at', ascending: false);
      return {'success': true, 'appointments': List<dynamic>.from(res)};
    } catch (e) {
      debugPrint('Supabase direct fetch appointments fallback notice: $e');
    }
    return {'success': false, 'appointments': <dynamic>[]};
  }

  /// Fetch live appointments from Express backend first (enriched with selectedDoctor, patient, clinic),
  /// with Direct 24/7 Supabase Cloud Fallback.
  Future<List<dynamic>> fetchAppointments({
    String? patientId,
    String? dentistId,
    String? clinicId,
    int? page,
    int? limit,
  }) async {
    final res = await fetchAppointmentsWithStatus(
      patientId: patientId,
      dentistId: dentistId,
      clinicId: clinicId,
      page: page,
      limit: limit,
    );
    return List<dynamic>.from(res['appointments'] ?? const []);
  }

  /// Test-only hook so widget tests can supply appointment rows without a backend.
  @visibleForTesting
  static Future<List<dynamic>> Function()? debugAdminAppointmentsOverride;

  /// READ-ONLY. Latest appointments across the platform for the Admin/Sub-Admin
  /// overview. Authorization is enforced server-side: Supabase RLS on the direct
  /// query, and the Express controller's role check on the fallback.
  /// Returns an empty list when the backend answers with no rows; throws when
  /// every source fails so the UI can show an error state.
  Future<List<dynamic>> fetchAllAppointmentsForAdmin({int limit = 200}) async {
    final override = debugAdminAppointmentsOverride;
    if (override != null) return override();

    // 1. Express backend first (enforces Admin/Sub-Admin auth & district restrictions)
    try {
      final response = await http
          .get(Uri.parse(ApiConstants.appointments), headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = List<dynamic>.from(data['appointments'] ?? const []);
        return list.length > limit ? list.sublist(0, limit) : list;
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return const <dynamic>[];
      }
    } catch (e) {
      debugPrint('Admin appointments Express API notice: $e');
    }

    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole.contains('sub-admin') || sessRole.contains('subadmin') || sessRole.contains('sub_admin')) {
      return const <dynamic>[];
    }

    // 2. Direct Supabase fallback with full relational joins on saved dentist_id & clinic_id
    try {
      final res = await Supabase.instance.client
          .from('appointments')
          .select(
            '*, patient:users!patient_id(id, name, email, phone), '
            'dentist:dentists!dentist_id(id, user_id, clinic_id, speciality, qualifications, users(id, name, phone, email), clinics(id, clinic_name, location)), '
            'clinic:clinics!clinic_id(id, clinic_name, location)',
          )
          .order('created_at', ascending: false)
          .limit(limit);
      return List<dynamic>.from(res);
    } catch (e) {
      debugPrint('Admin appointments Supabase join notice: $e');
      final fallbackRes = await Supabase.instance.client
          .from('appointments')
          .select('*')
          .order('created_at', ascending: false)
          .limit(limit);
      return List<dynamic>.from(fallbackRes);
    }
  }

  /// Generates a unique 1-on-1 Chat Room ID between a Patient and a Doctor
  static String getChatRoomId({required String patientIdOrName, required String dentistIdOrName}) {
    final pClean = patientIdOrName.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '_');
    final dClean = dentistIdOrName.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '_').replaceFirst(RegExp(r'^DR_'), '');
    final pFinal = pClean.isEmpty ? 'PATIENT' : pClean;
    final dFinal = dClean.isEmpty ? 'DOCTOR' : dClean;
    return 'CHAT_${pFinal}_$dFinal';
  }

  /// Centralized room ID normalization helper
  static String normalizeRoomId(String roomId) {
    if (roomId.trim().isEmpty) return 'CHAT_PATIENT_DOCTOR';
    final cleaned = roomId.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '_');
    if (cleaned.startsWith('CHAT_') || cleaned.startsWith('ROOM_')) {
      return cleaned;
    }
    return cleaned.startsWith('PATIENT_') ? cleaned : 'PATIENT_$cleaned';
  }

  /// Returns all compatible room ID aliases (single/double underscore, legacy PATIENT_<NAME>, hyphenated)
  /// so Patient, Doctor, Clinic, and Admin always read the same thread regardless of 'Dr.' prefix formatting.
  static List<String> getCandidateRoomIds(String roomId, {String? patientName, String? doctorName}) {
    final norm = normalizeRoomId(roomId);
    final collapsed = norm.replaceAll(RegExp(r'_+'), '_');
    final set = <String>{
      norm,
      collapsed,
      norm.replaceAll('_', '-'),
      collapsed.replaceAll('_', '-'),
      if (roomId.trim().isNotEmpty) roomId.trim(),
    };
    if (patientName != null && patientName.trim().isNotEmpty) {
      final pTok = patientName.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
      if (pTok.isNotEmpty) {
        set.add('PATIENT_$pTok');
        if (doctorName != null && doctorName.trim().isNotEmpty) {
          set.add(getChatRoomId(patientIdOrName: patientName, dentistIdOrName: doctorName));
          final bareDoc = doctorName.trim().replaceFirst(RegExp(r'^Dr\.?\s*', caseSensitive: false), '');
          set.add(getChatRoomId(patientIdOrName: patientName, dentistIdOrName: bareDoc));
        }
      }
    }
    return set.where((s) => s.trim().isNotEmpty).toList();
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String senderId,
    required String message,
    required String roomId,
    String? receiverId,
    String? type,
    String? senderRole,
  })? debugSendMessageOverride;

  @visibleForTesting
  static Future<List<dynamic>> Function({required String roomId})? debugFetchChatMessagesOverride;

  @visibleForTesting
  static Future<List<dynamic>> Function()? debugFetchConversationsOverride;

  @visibleForTesting
  static Future<bool> Function(String id, {String? status, bool? isActive})? debugToggleSubAdminStatusOverride;

  /// Send a live chat message via Express Backend API first (single authoritative write,
  /// enforces RBAC + prevents duplicates), falling back to direct Supabase only if unreachable.
  Future<Map<String, dynamic>> sendMessage({
    required String senderId,
    required String message,
    required String roomId,
    String? receiverId,
    String? type,
    String? senderRole,
    String? clientMessageId,
  }) async {
    if (debugSendMessageOverride != null) {
      return debugSendMessageOverride!(
        senderId: senderId,
        message: message,
        roomId: roomId,
        receiverId: receiverId,
        type: type,
        senderRole: senderRole,
      );
    }

    final trimmed = message.trim();
    if (trimmed.isEmpty) {
      return {'success': false, 'message': 'Message cannot be empty.'};
    }

    final normRoom = normalizeRoomId(roomId);
    final effectiveClientMessageId =
        (clientMessageId != null && clientMessageId.trim().isNotEmpty)
            ? clientMessageId.trim()
            : 'cli_${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(999999)}';
    final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    final cleanSenderId = senderId.trim();
    final validSenderUuid = uuidRegex.hasMatch(cleanSenderId) ? cleanSenderId : null;
    final cleanReceiverId = receiverId?.trim() ?? '';
    final validReceiverUuid = uuidRegex.hasMatch(cleanReceiverId) ? cleanReceiverId : null;

    // 1. Authoritative Express / Edge Functions Backend API (handles UUID resolution, RBAC, idempotency, and Supabase persistence)
    bool serverMayHaveCommitted = false;
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse(ApiConstants.chatSend));
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({
          'senderId': cleanSenderId,
          'message': trimmed,
          'roomId': normRoom,
          'clientMessageId': effectiveClientMessageId,
          if (type != null) 'type': type,
          if (cleanReceiverId.isNotEmpty) 'receiverId': cleanReceiverId,
          if (senderRole != null) 'senderRole': senderRole,
        }),
      ).timeout(const Duration(seconds: 35));

      Map<String, dynamic> resBody = {};
      try {
        resBody = jsonDecode(response.body) as Map<String, dynamic>;
      } catch (_) {}

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {
          'success': true,
          'message': resBody['message'] ?? 'Chat message sent successfully.',
          if (resBody['chat'] != null) 'chat': resBody['chat'],
        };
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403) {
        return {
          'success': false,
          'status': response.statusCode,
          'message': resBody['message'] ?? 'Not authorized to send message.',
        };
      }
      // Server responded with 5xx — message might already have been committed; do NOT blind-insert a duplicate.
      serverMayHaveCommitted = response.statusCode >= 500;
      if (serverMayHaveCommitted) {
        return {
          'success': false,
          'status': response.statusCode,
          'message': resBody['message'] ?? 'Server error while sending message. Please refresh before retrying.',
        };
      }
      throw Exception(resBody['message'] ?? 'Server error ${response.statusCode}');
    } on TimeoutException {
      // Request may have committed on the server during cold start — never duplicate via fallback insert!
      return {
        'success': false,
        'message': 'Request timed out. Please refresh chat to confirm delivery before resending.',
      };
    } catch (e) {
      debugPrint('Express chat send notice ($e), checking Supabase fallback...');
    }

    // 2. Single Direct Supabase fallback ONLY if the HTTP endpoint was genuinely unreachable.
    // Checks for a recent identical row first and NEVER chains multiple insert retries.
    try {
      final client = Supabase.instance.client;
      String? authUserId;
      try {
        authUserId = client.auth.currentUser?.id;
      } catch (_) {}
      final sessionUserId = SessionService().currentSession?.canonicalUserId ?? '';
      String? effectiveSenderUuid = validSenderUuid ??
          (uuidRegex.hasMatch(sessionUserId) ? sessionUserId : null) ??
          (authUserId != null && uuidRegex.hasMatch(authUserId) ? authUserId : null);

      if (effectiveSenderUuid != null) {
        try {
          final dRow = await client
              .from('dentists')
              .select('user_id')
              .eq('id', effectiveSenderUuid)
              .maybeSingle();
          if (dRow != null && dRow['user_id'] != null && uuidRegex.hasMatch(dRow['user_id'].toString())) {
            effectiveSenderUuid = dRow['user_id'].toString();
          }
        } catch (_) {}
      }

      String? effectiveReceiverUuid = validReceiverUuid;
      if (effectiveReceiverUuid != null) {
        try {
          final dRow = await client
              .from('dentists')
              .select('user_id')
              .eq('id', effectiveReceiverUuid)
              .maybeSingle();
          if (dRow != null && dRow['user_id'] != null && uuidRegex.hasMatch(dRow['user_id'].toString())) {
            effectiveReceiverUuid = dRow['user_id'].toString();
          }
        } catch (_) {}
      }

      // Guard against duplicate DB record if a prior attempt already committed
      try {
        final sinceIso = DateTime.now().toUtc().subtract(const Duration(seconds: 10)).toIso8601String();
        var dupQuery = client
            .from('chat_messages')
            .select()
            .eq('room_id', normRoom)
            .eq('message', trimmed)
            .gte('created_at', sinceIso);
        if (effectiveSenderUuid != null) {
          dupQuery = dupQuery.eq('sender_id', effectiveSenderUuid);
        }
        final existing = await dupQuery.limit(1);
        if (existing.isNotEmpty) {
          return {
            'success': true,
            'message': 'Chat message sent successfully.',
            'chat': existing.first,
          };
        }
      } catch (_) {}

      final payload = <String, dynamic>{
        'room_id': normRoom,
        if (effectiveSenderUuid != null) 'sender_id': effectiveSenderUuid,
        if (effectiveReceiverUuid != null) 'receiver_id': effectiveReceiverUuid,
        'message': trimmed,
        'type': type ?? 'text',
        'read': false,
      };

      final inserted = await client
          .from('chat_messages')
          .insert(payload)
          .select()
          .maybeSingle();
      return {
        'success': true,
        'message': 'Chat message sent successfully.',
        if (inserted != null) 'chat': inserted,
      };
    } catch (sbErr) {
      debugPrint('Supabase chat message fallback failed: $sbErr');
      return {
        'success': false,
        'message': 'Failed to send message. Please check your connection and try again.',
      };
    }
  }

  /// Fetch chat messages with explicit success/error status so UI can show proper
  /// error & retry states instead of confusing failures with an empty conversation.
  Future<Map<String, dynamic>> fetchChatMessagesWithStatus({
    required String roomId,
    bool markRead = false,
  }) async {
    if (debugFetchChatMessagesOverride != null) {
      final msgs = await debugFetchChatMessagesOverride!(roomId: roomId);
      return {'success': true, 'statusCode': 200, 'messages': msgs};
    }

    final norm = normalizeRoomId(roomId);
    final candidates = getCandidateRoomIds(roomId);
    final orFilter = candidates.map((r) => 'room_id.eq.$r').join(',');

    // 1. Express / Edge Functions Backend primary (handles RBAC + Sub-Admin 403 + Audit logging)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/chat/messages'),
      ).replace(
        queryParameters: {
          'roomId': norm,
          if (markRead) 'markRead': 'true',
        },
      );
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data is Map && data['messages'] is List
            ? List<dynamic>.from(data['messages'] as List)
            : <dynamic>[];
        return {
          'success': true,
          'statusCode': 200,
          'messages': list,
        };
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        String msg = 'You are not authorized to access this conversation.';
        try {
          final parsed = jsonDecode(response.body);
          if (parsed is Map && parsed['message']?.toString().trim().isNotEmpty == true) {
            msg = parsed['message'].toString().trim();
          }
        } catch (_) {}
        debugPrint('🔒 Chat messages access denied (${response.statusCode}).');
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': msg,
          'messages': <dynamic>[],
        };
      }
    } catch (e) {
      debugPrint('Express backend fetch chat messages notice: $e');
    }

    // 2. Direct Supabase query fallback when Edge Functions / Express is unreachable
    try {
      final client = Supabase.instance.client;
      final res = await client
          .from('chat_messages')
          .select('*, sender:users!sender_id(id, name, email, role), receiver:users!receiver_id(id, name, email, role)')
          .or(orFilter)
          .order('created_at', ascending: true);
      return {'success': true, 'statusCode': 200, 'messages': List<dynamic>.from(res)};
    } catch (e) {
      try {
        final client = Supabase.instance.client;
        final res = await client
            .from('chat_messages')
            .select('*, sender:users!sender_id(id, name, email, role)')
            .or(orFilter)
            .order('created_at', ascending: true);
        return {'success': true, 'statusCode': 200, 'messages': List<dynamic>.from(res)};
      } catch (err) {
        try {
          final client = Supabase.instance.client;
          final res = await client
              .from('chat_messages')
              .select('*')
              .or(orFilter)
              .order('created_at', ascending: true);
          return {'success': true, 'statusCode': 200, 'messages': List<dynamic>.from(res)};
        } catch (err2) {
          debugPrint('Supabase direct fetch chat messages notice: $err2');
        }
      }
    }
    return {
      'success': false,
      'statusCode': 0,
      'message': 'Unable to load conversation history. Please check your connection and try again.',
      'messages': <dynamic>[],
    };
  }

  /// Fetch chat messages thread from Backend API (RBAC-enforced) with Supabase fallback
  Future<List<dynamic>> fetchChatMessages({required String roomId, bool markRead = false}) async {
    final res = await fetchChatMessagesWithStatus(roomId: roomId, markRead: markRead);
    final list = res['messages'];
    return list is List ? List<dynamic>.from(list) : <dynamic>[];
  }

  /// Mark all unread messages in a chat room as read for the current user
  Future<bool> markChatRoomRead({required String roomId, String? currentUserId}) async {
    final norm = normalizeRoomId(roomId);
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/chat/read'));
      final response = await _httpPost(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode({'roomId': norm}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) return true;
      if (response.statusCode == 401 || response.statusCode == 403) return false;
    } catch (_) {}

    try {
      final client = Supabase.instance.client;
      var query = client.from('chat_messages').update({'read': true}).eq('room_id', norm).eq('read', false);
      if (currentUserId != null && currentUserId.trim().isNotEmpty) {
        query = query.or('sender_id.is.null,sender_id.neq.${currentUserId.trim()}');
      }
      await query;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Delete single message or clear all chat messages in a room
  Future<bool> clearChatMessages({required String roomId, String? messageId}) async {
    final norm = normalizeRoomId(roomId);
    final hyph = norm.replaceAll('_', '-');

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/chat/clear'));
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({
          'roomId': norm,
          if (messageId != null) 'messageId': messageId,
        }),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['success'] == true;
      }
      if (response.statusCode == 401 || response.statusCode == 403) return false;
    } catch (e) {
      debugPrint('Clear chat backend error: $e');
    }

    // Fallback: Direct Supabase deletion
    try {
      final client = Supabase.instance.client;
      if (messageId != null && messageId.isNotEmpty) {
        await client.from('chat_messages').delete().eq('id', messageId);
      } else {
        await client.from('chat_messages').delete().or('room_id.eq.$norm,room_id.eq.$hyph,room_id.eq.$roomId');
      }
      return true;
    } catch (e) {
      debugPrint('Supabase direct clear chat notice: $e');
      return false;
    }
  }

  /// Fetch all active patient-doctor chat conversations (Role-enforced, strictly forbidden for Sub-Admins)
  /// Resolves an existing persisted roomId (including legacy migrated room IDs like `CHAT_ANU__SRI`)
  /// from fetched conversations matching the target doctor ID or doctor name.
  static String? resolveExistingChatRoomId(
    List<dynamic> conversations, {
    String? doctorId,
    String? doctorUserId,
    required String doctorName,
  }) {
    final candidateIds = <String>{
      if (doctorId != null && doctorId.trim().isNotEmpty) doctorId.trim(),
      if (doctorUserId != null && doctorUserId.trim().isNotEmpty) doctorUserId.trim(),
    };
    final cleanDoc = doctorName
        .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();

    for (final raw in conversations) {
      if (raw is! Map) continue;
      final roomId = (raw['roomId'] ?? raw['legacyRoomId'] ?? raw['legacy_room_id'] ?? '').toString().trim();
      if (roomId.isEmpty) continue;

      final convDocId = (raw['doctorId'] ?? raw['doctorUserId'] ?? '').toString().trim();
      if (convDocId.isNotEmpty && candidateIds.contains(convDocId)) {
        return normalizeRoomId(roomId);
      }
      final senderIds = raw['senderIds'];
      final receiverIds = raw['receiverIds'];
      if ((senderIds is Iterable && senderIds.any((e) => candidateIds.contains(e?.toString().trim()))) ||
          (receiverIds is Iterable && receiverIds.any((e) => candidateIds.contains(e?.toString().trim())))) {
        return normalizeRoomId(roomId);
      }
      final convDocName = (raw['doctorName'] ?? '')
          .toString()
          .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
          .trim()
          .toLowerCase();
      if (cleanDoc.isNotEmpty && convDocName.isNotEmpty && (convDocName == cleanDoc || convDocName.contains(cleanDoc))) {
        return normalizeRoomId(roomId);
      }
      final normalizedRoom = normalizeRoomId(roomId);
      if (cleanDoc.isNotEmpty && normalizedRoom.toLowerCase().endsWith('__${cleanDoc.replaceAll(' ', '_')}')) {
        return normalizedRoom;
      }
    }
    return null;
  }

  Future<List<dynamic>> fetchConversations({String? currentUserId}) async {
    if (debugFetchConversationsOverride != null) {
      return debugFetchConversationsOverride!();
    }

    // 1. Express backend call (handles RBAC and Admin audit logs)
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/chat/conversations'));
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['conversations'] ?? [];
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('🔒 Conversations access restricted (${response.statusCode}).');
        return [];
      }
    } catch (e) {
      debugPrint('Fetch conversations error: $e');
    }

    // 2. Direct Supabase query fallback
    try {
      final client = Supabase.instance.client;
      final msgs = await client
          .from('chat_messages')
          .select('*, sender:users!sender_id(id, name, email, role)')
          .order('created_at', ascending: false);
      if (msgs.isNotEmpty) {
        final Map<String, dynamic> roomMap = {};
        for (final m in msgs) {
          final rId = normalizeRoomId((m['room_id'] ?? '').toString());
          final senderObj = m['sender'] as Map<String, dynamic>?;
          final isUnreadForViewer = (m['read'] != true) &&
              (currentUserId == null || currentUserId.isEmpty || m['sender_id']?.toString() != currentUserId);
          if (!roomMap.containsKey(rId)) {
            final isDoc = (m['type'] == 'doctor' || senderObj?['role'] == 'Dentist' || senderObj?['role'] == 'Doctor');
            roomMap[rId] = {
              'roomId': rId,
              'patientName': () {
              final stripped = rId
                  .replaceFirst(RegExp(r'^(?:PATIENT|CHAT)[-_]+', caseSensitive: false), '')
                  .trim();
              if (stripped.isEmpty ||
                  RegExp(r'^[0-9a-fA-F]{8}[-_][0-9a-fA-F]{4}[-_][0-9a-fA-F-_]{16,}$').hasMatch(stripped) ||
                  RegExp(r'^[0-9a-fA-F-]{20,}$').hasMatch(stripped)) {
                return 'Patient Consultation';
              }
              final cleaned = stripped.replaceAll('_', ' ').trim();
              return cleaned.isNotEmpty ? cleaned : 'Patient Consultation';
            }(),
              'doctorName': isDoc ? (senderObj?['name'] ?? 'Doctor') : 'Doctor',
              'lastMessage': m['message'],
              'lastMessageType': m['type'],
              'lastMessageTime': m['created_at'],
              'totalMessages': 1,
              'unreadCount': isUnreadForViewer ? 1 : 0,
            };
          } else {
            roomMap[rId]['totalMessages'] = (roomMap[rId]['totalMessages'] as int) + 1;
            if (isUnreadForViewer) {
              roomMap[rId]['unreadCount'] = (roomMap[rId]['unreadCount'] as int) + 1;
            }
          }
        }
        return roomMap.values.toList();
      }
    } catch (e) {
      debugPrint('Supabase direct fetch conversations fallback notice: $e');
    }

    return [];
  }

  /// Fetch Main Admin chat audit logs
  Future<List<dynamic>> fetchChatAuditLogs({String? action, String? targetResource}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/chat/audit-logs')).replace(queryParameters: {
        if (action != null) 'action': action,
        if (targetResource != null) 'targetResource': targetResource,
      });
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['logs'] ?? [];
      }
    } catch (e) {
      debugPrint('Fetch chat audit logs error: $e');
    }
    return [];
  }

  // ─────────────────────────────────────────────
  // DENTAL HEALTH RECORDS & DOCTOR SHARING (PATIENT <-> DOCTOR)
  // ─────────────────────────────────────────────

  static final Map<String, Uint8List> _recordBytesCache = {};
  static final List<Map<String, dynamic>> _fallbackMedicalRecords = [];

  static void cacheRecordBytes(String storageKey, Uint8List bytes) {
    if (storageKey.isNotEmpty) {
      _recordBytesCache[storageKey] = bytes;
    }
  }

  static Uint8List? getCachedRecordBytes(String storageKey) {
    if (storageKey.isEmpty) return null;
    return _recordBytesCache[storageKey];
  }

  static const List<String> _allowedRecordCategories = [
    'Health Record',
    'Prescription',
    'Medical Report',
    'Lab Report',
    'X-Ray / Scan',
    'Clinical Document',
    'Dental X-ray',
    'Dental Report',
    'Treatment Documents',
    'Other',
  ];

  static const List<String> _allowedRecordExtensions = ['jpg', 'jpeg', 'png', 'pdf'];
  static const int _maxRecordFileSizeBytes = 20 * 1024 * 1024; // 20 MB

  static Map<String, dynamic> _parseNotesJson(dynamic rawNotes) {
    if (rawNotes == null) return <String, dynamic>{};
    if (rawNotes is Map) return Map<String, dynamic>.from(rawNotes);
    final str = rawNotes.toString().trim();
    if (str.startsWith('{') && str.endsWith('}')) {
      try {
        final decoded = jsonDecode(str);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  static Map<String, dynamic> formatMedicalRecordRow(Map<String, dynamic> row) {
    // If already formatted from Express API
    if (row.containsKey('recordSource') && row.containsKey('sharedWith') && !row.containsKey('notes')) {
      final copy = Map<String, dynamic>.from(row);
      copy['sharedWith'] = (copy['sharedWith'] is List)
          ? (copy['sharedWith'] as List).map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{}).toList()
          : <Map<String, dynamic>>[];
      copy['sharedWithClinics'] = (copy['sharedWithClinics'] is List)
          ? (copy['sharedWithClinics'] as List).map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{}).toList()
          : <Map<String, dynamic>>[];
      copy['shareAuditLog'] = (copy['shareAuditLog'] is List)
          ? (copy['shareAuditLog'] as List).map((e) => e is Map ? Map<String, dynamic>.from(e) : <String, dynamic>{}).toList()
          : <Map<String, dynamic>>[];
      return copy;
    }

    final parsedNotes = _parseNotesJson(row['notes']);
    final patientObj = row['patient'] is Map ? Map<String, dynamic>.from(row['patient']) : <String, dynamic>{};

    String storageKey = (parsedNotes['storageKey'] ?? row['storageKey'] ?? '').toString();
    if (storageKey.isEmpty && row['xray_urls'] is List && (row['xray_urls'] as List).isNotEmpty) {
      storageKey = (row['xray_urls'] as List).first.toString();
    }
    if (storageKey.isEmpty && row['lab_report_urls'] is List && (row['lab_report_urls'] as List).isNotEmpty) {
      storageKey = (row['lab_report_urls'] as List).first.toString();
    }

    final rawType = (parsedNotes['type'] ?? row['type'] ?? '').toString();
    final category = (parsedNotes['category'] ?? row['category'] ?? (rawType == 'xray' ? 'Dental X-ray' : rawType == 'prescription' ? 'Prescription' : 'Other')).toString();
    final title = (parsedNotes['title'] ?? row['title'] ?? row['diagnosis'] ?? 'Health Record').toString();
    final description = (parsedNotes['description'] ?? row['description'] ?? parsedNotes['subtitle'] ?? row['subtitle'] ?? '').toString();
    final fileName = (parsedNotes['fileName'] ?? row['fileName'] ?? '').toString();
    final fileType = (parsedNotes['fileType'] ?? row['fileType'] ?? '').toString().toUpperCase();
    final mimeType = (parsedNotes['mimeType'] ?? row['mimeType'] ?? '').toString();
    final fileSize = int.tryParse((parsedNotes['fileSize'] ?? row['fileSize'] ?? '0').toString()) ?? 0;

    final List<Map<String, dynamic>> sharedWith = [];
    final rawShared = parsedNotes['sharedWith'] ?? row['sharedWith'];
    if (rawShared is List) {
      for (final item in rawShared) {
        if (item is Map) {
          sharedWith.add(Map<String, dynamic>.from(item));
        }
      }
    }

    final List<Map<String, dynamic>> sharedWithClinics = [];
    final rawClinicShares = parsedNotes['sharedWithClinics'] ?? row['sharedWithClinics'];
    if (rawClinicShares is List) {
      for (final item in rawClinicShares) {
        if (item is Map) {
          sharedWithClinics.add(Map<String, dynamic>.from(item));
        }
      }
    }

    final List<Map<String, dynamic>> shareAuditLog = [];
    final rawAuditLog = parsedNotes['shareAuditLog'] ?? row['shareAuditLog'];
    if (rawAuditLog is List) {
      for (final item in rawAuditLog) {
        if (item is Map) {
          shareAuditLog.add(Map<String, dynamic>.from(item));
        }
      }
    }

    final uploadedAt = (parsedNotes['uploadedAt'] ?? row['uploadedAt'] ?? row['date'] ?? row['created_at'] ?? DateTime.now().toIso8601String()).toString();
    final updatedAt = (parsedNotes['updatedAt'] ?? row['updatedAt'] ?? row['updated_at'] ?? uploadedAt).toString();

    return {
      'id': (row['id'] ?? row['_id'] ?? '').toString(),
      'patientId': (row['patient_id'] ?? row['patientId'] ?? parsedNotes['patientId'] ?? '').toString(),
      'patientName': () {
        for (final candidate in [
          patientObj['name'],
          row['patientName'],
          row['patient_name'],
          parsedNotes['patientName'],
          parsedNotes['patient_name'],
        ]) {
          final s = (candidate ?? '').toString().trim();
          final lower = s.toLowerCase();
          if (s.isNotEmpty &&
              lower != 'patient' &&
              lower != 'patient consultation' &&
              lower != 'null' &&
              !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
            return s;
          }
        }
        return (parsedNotes['patientName'] ?? row['patientName'] ?? patientObj['name'] ?? '').toString();
      }(),
      'dentistId': (row['dentist_id'] ?? row['dentistId'] ?? parsedNotes['dentistId'] ?? '').toString(),
      'appointmentId': (row['appointment_id'] ?? row['appointmentId'] ?? parsedNotes['appointmentId'] ?? '').toString(),
      'recordSource': (parsedNotes['recordSource'] ?? row['recordSource'] ?? (fileName.isNotEmpty ? 'patient_upload' : 'doctor_issued')).toString(),
      'type': rawType.isNotEmpty
          ? rawType
          : (category == 'Dental X-ray' ? 'xray' : category == 'Prescription' ? 'prescription' : 'document'),
      'title': title,
      'category': category,
      'specialty': (parsedNotes['specialty'] ?? row['specialty'] ?? '').toString(),
      'department': (parsedNotes['department'] ?? row['department'] ?? '').toString(),
      'diagnosis': (parsedNotes['diagnosis'] ?? row['diagnosis'] ?? title).toString(),
      'symptoms': (parsedNotes['symptoms'] ?? row['symptoms'] ?? '').toString(),
      'clinicalSections': parsedNotes['clinicalSections'] is Map
          ? Map<String, dynamic>.from(parsedNotes['clinicalSections'] as Map)
          : (row['clinicalSections'] is Map ? Map<String, dynamic>.from(row['clinicalSections'] as Map) : <String, dynamic>{}),
      'followUpDate': (parsedNotes['followUpDate'] ?? row['followUpDate'] ?? '').toString(),
      'instructions': (parsedNotes['instructions'] ?? row['instructions'] ?? '').toString(),
      'doctorQualification': (parsedNotes['doctorQualification'] ?? row['doctorQualification'] ?? '').toString(),
      'approvedByDoctor': parsedNotes['approvedByDoctor'] == true || row['approvedByDoctor'] == true,
      'description': description,
      'subtitle': description.isNotEmpty ? description : category,
      'doctorName': (parsedNotes['doctorName'] ?? parsedNotes['doctor_name'] ?? row['doctorName'] ?? '').toString(),
      'clinicName': (parsedNotes['clinicName'] ?? parsedNotes['clinic_name'] ?? parsedNotes['hospitalOrLabName'] ?? row['clinicName'] ?? '').toString(),
      'hospitalOrLabName': (parsedNotes['hospitalOrLabName'] ?? parsedNotes['clinicName'] ?? parsedNotes['clinic_name'] ?? row['hospitalOrLabName'] ?? '').toString(),
      'recordDate': (parsedNotes['recordDate'] ?? row['recordDate'] ?? '').toString(),
      'captureSource': (parsedNotes['captureSource'] ?? row['captureSource'] ?? (fileName.isNotEmpty ? 'file_upload' : 'doctor_issued')).toString(),
      'pageCount': int.tryParse((parsedNotes['pageCount'] ?? row['pageCount'] ?? '1').toString()) ?? 1,
      'fileName': fileName,
      'fileType': fileType,
      'mimeType': mimeType,
      'fileSize': fileSize,
      'storageKey': storageKey,
      'storageProvider': (parsedNotes['storageProvider'] ?? 'supabase').toString(),
      'sharedWith': sharedWith,
      'sharedWithClinics': sharedWithClinics,
      'shareAuditLog': shareAuditLog,
      'date': uploadedAt.contains('T') ? uploadedAt.split('T').first : uploadedAt,
      'uploadedAt': uploadedAt,
      'updatedAt': updatedAt,
      'items': (row['prescriptions'] is List)
          ? row['prescriptions']
          : ((row['items'] is List) ? row['items'] : []),
    };
  }

  static bool isDoctorAuthorizedForRecordMap(
    Map<String, dynamic> record, {
    required String doctorId,
    String? doctorUserId,
    String? doctorEmail,
  }) {
    final targetIds = <String>{
      if (doctorId.trim().isNotEmpty) doctorId.trim().toLowerCase(),
      if (doctorUserId != null && doctorUserId.trim().isNotEmpty) doctorUserId.trim().toLowerCase(),
      if (doctorEmail != null && doctorEmail.trim().isNotEmpty) doctorEmail.trim().toLowerCase(),
    };
    if (targetIds.isEmpty) return false;

    final sharedWith = record['sharedWith'];
    if (sharedWith is List) {
      for (final item in sharedWith) {
        if (item is Map) {
          final dId = (item['doctorId'] ?? '').toString().trim().toLowerCase();
          final dUserId = (item['doctorUserId'] ?? '').toString().trim().toLowerCase();
          final dEmail = (item['doctorEmail'] ?? '').toString().trim().toLowerCase();
          if ((dId.isNotEmpty && targetIds.contains(dId)) ||
              (dUserId.isNotEmpty && targetIds.contains(dUserId)) ||
              (dEmail.isNotEmpty && targetIds.contains(dEmail))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Strictly verifies Clinic authorization against `sharedWithClinics` (separate from Doctor grants)
  static bool isClinicAuthorizedForRecordMap(
    Map<String, dynamic> record, {
    required String clinicId,
    String? clinicUserId,
    String? clinicEmail,
  }) {
    final targetIds = <String>{
      if (clinicId.trim().isNotEmpty) clinicId.trim().toLowerCase(),
      if (clinicUserId != null && clinicUserId.trim().isNotEmpty) clinicUserId.trim().toLowerCase(),
      if (clinicEmail != null && clinicEmail.trim().isNotEmpty) clinicEmail.trim().toLowerCase(),
    };
    if (targetIds.isEmpty) return false;

    final sharedWithClinics = record['sharedWithClinics'];
    if (sharedWithClinics is List) {
      for (final item in sharedWithClinics) {
        if (item is Map) {
          final cId = (item['clinicId'] ?? '').toString().trim().toLowerCase();
          final cUid = (item['clinicUserId'] ?? '').toString().trim().toLowerCase();
          final cEmail = (item['clinicEmail'] ?? '').toString().trim().toLowerCase();
          if ((cId.isNotEmpty && targetIds.contains(cId)) ||
              (cUid.isNotEmpty && targetIds.contains(cUid)) ||
              (cEmail.isNotEmpty && targetIds.contains(cEmail))) {
            return true;
          }
        }
      }
    }
    return false;
  }

  /// Fetch patient records explicitly shared with the currently authenticated Clinic
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function({
    String? clinicId,
    String? clinicUserId,
    String? clinicEmail,
    String? patientId,
  })? debugFetchSharedRecordsForClinicOverride;

  Future<List<Map<String, dynamic>>> fetchSharedRecordsForClinic({
    String? clinicId,
    String? clinicUserId,
    String? clinicEmail,
    String? patientId,
  }) async {
    final override = debugFetchSharedRecordsForClinicOverride;
    if (override != null) {
      return override(
        clinicId: clinicId,
        clinicUserId: clinicUserId,
        clinicEmail: clinicEmail,
        patientId: patientId,
      );
    }

    try {
      final params = <String, String>{};
      if (clinicId != null && clinicId.trim().isNotEmpty) params['clinicId'] = clinicId.trim();
      if (patientId != null && patientId.trim().isNotEmpty) params['patientId'] = patientId.trim();
      final uri = Uri.parse('${ApiConstants.records}/shared-with-clinic')
          .replace(queryParameters: params.isNotEmpty ? params : null);
      final response = await _httpGet(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['success'] == true && decoded['records'] is List) {
          return (decoded['records'] as List)
              .whereType<Map>()
              .map((e) => formatMedicalRecordRow(Map<String, dynamic>.from(e)))
              .toList();
        }
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        return <Map<String, dynamic>>[];
      }
    } catch (e) {
      debugPrint('Express fetchSharedRecordsForClinic notice: $e');
    }

    // Offline/unit-test fallback strictly filtered by clinicId/clinicUserId/clinicEmail
    final cId = (clinicId ?? '').trim();
    final cUid = (clinicUserId ?? '').trim();
    final cEmail = (clinicEmail ?? '').trim();
    if (cId.isEmpty && cUid.isEmpty && cEmail.isEmpty) return <Map<String, dynamic>>[];

    return _fallbackMedicalRecords
        .map((r) => formatMedicalRecordRow(Map<String, dynamic>.from(r)))
        .where((rec) {
          if (patientId != null && patientId.trim().isNotEmpty) {
            if ((rec['patientId'] ?? '').toString().trim() != patientId.trim()) return false;
          }
          return isClinicAuthorizedForRecordMap(
            rec,
            clinicId: cId,
            clinicUserId: cUid.isNotEmpty ? cUid : null,
            clinicEmail: cEmail.isNotEmpty ? cEmail : null,
          );
        })
        .toList();
  }

  Future<String?> _resolvePatientUuid(String? rawPatientId) async {
    if (rawPatientId == null || rawPatientId.trim().isEmpty) return null;
    final clean = rawPatientId.trim();
    final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    if (uuidRegex.hasMatch(clean)) return clean;

    try {
      final client = Supabase.instance.client;
      final u = await client
          .from('users')
          .select('id')
          .or('email.ilike.$clean,phone.eq.$clean,name.ilike.$clean')
          .limit(1)
          .maybeSingle();
      if (u != null && u['id'] != null) return u['id'].toString();
    } catch (_) {}
    return clean;
  }

  /// Fetch medical records and prescriptions (Express-first with RBAC, Supabase fallback when unreachable).
  Future<Map<String, dynamic>> fetchMedicalRecordsWithStatus({
    String? patientId,
    String? doctorId,
    int? page,
    int? limit,
  }) async {
    final Map<String, Map<String, dynamic>> merged = {};
    bool remoteSucceeded = false;

    // 1. Primary Express Backend API (enforces doctor-patient / sub-admin / patient RBAC & returns formatRecord metadata)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode})> loadRecPage(int targetPage) async {
        final uri = Uri.parse(ApiConstants.records).replace(queryParameters: {
          if (patientId != null && patientId.trim().isNotEmpty) 'patientId': patientId.trim(),
          if (doctorId != null && doctorId.trim().isNotEmpty) 'doctorId': doctorId.trim(),
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await _httpGet(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('medical_records', data['pagination']);
        }
        final list = data is Map ? (data['records'] ?? const []) : const [];
        return (
          items: list is List ? List<dynamic>.from(list) : <dynamic>[],
          meta: meta,
          statusCode: 200,
        );
      }

      final first = await loadRecPage(page ?? 1);
      if (first.statusCode == 200) {
        remoteSucceeded = true;
        final allRecords = (page != null && page > 0)
            ? first.items
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: first.items,
                firstPageMeta: first.meta,
                idOf: (r) => r is Map ? (r['id'] ?? r['_id'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final r = await loadRecPage(nextPage);
                  return (items: r.items, meta: r.meta);
                },
              );
        for (final item in allRecords) {
          if (item is Map) {
            final formatted = formatMedicalRecordRow(Map<String, dynamic>.from(item));
            final id = formatted['id']?.toString() ?? '';
            if (id.isNotEmpty) {
              merged[id] = formatted;
            }
          }
        }
      } else if (first.statusCode == 401 || first.statusCode == 403) {
        return {'success': false, 'statusCode': first.statusCode, 'records': <dynamic>[]};
      }
    } catch (e) {
      debugPrint('Express fetch medical records notice: $e');
    }

    final resolvedPatientId = await _resolvePatientUuid(patientId);

    // 2. Direct Supabase fallback ONLY when Express could not be reached
    if (!remoteSucceeded) {
      try {
        final client = Supabase.instance.client;
        var query = client.from('medical_records').select('*, patient:users!patient_id(id, name, email, phone)');
        if (resolvedPatientId != null && resolvedPatientId.isNotEmpty) {
          final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          if (uuidRegex.hasMatch(resolvedPatientId)) {
            query = query.eq('patient_id', resolvedPatientId);
          }
        }
        final res = await query.order('created_at', ascending: false);
        remoteSucceeded = true;
        for (final row in res) {
          final formatted = formatMedicalRecordRow(Map<String, dynamic>.from(row));
          final id = formatted['id']?.toString() ?? '';
          if (id.isNotEmpty) {
            if (resolvedPatientId != null && resolvedPatientId.isNotEmpty) {
              if (formatted['patientId'] == resolvedPatientId || formatted['patientId'] == patientId) {
                merged[id] = formatted;
              }
            } else {
              merged[id] = formatted;
            }
          }
        }
      } catch (e) {
        try {
          final client = Supabase.instance.client;
          var simpleQuery = client.from('medical_records').select('*');
          if (resolvedPatientId != null && resolvedPatientId.isNotEmpty) {
            final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
            if (uuidRegex.hasMatch(resolvedPatientId)) {
              simpleQuery = simpleQuery.eq('patient_id', resolvedPatientId);
            }
          }
          final res = await simpleQuery.order('created_at', ascending: false);
          remoteSucceeded = true;
          for (final row in res) {
            final formatted = formatMedicalRecordRow(Map<String, dynamic>.from(row));
            final id = formatted['id']?.toString() ?? '';
            if (id.isNotEmpty) merged[id] = formatted;
          }
        } catch (_) {}
      }
    }

    // 3. Include in-memory fallback records (used in offline/unit test environments)
    for (final rec in _fallbackMedicalRecords) {
      final formatted = formatMedicalRecordRow(rec);
      final id = formatted['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      if (resolvedPatientId != null && resolvedPatientId.isNotEmpty) {
        if (formatted['patientId'] == resolvedPatientId || formatted['patientId'] == patientId) {
          merged.putIfAbsent(id, () => formatted);
        }
      } else {
        merged.putIfAbsent(id, () => formatted);
      }
    }

    var results = merged.values.toList();
    if (doctorId != null && doctorId.trim().isNotEmpty) {
      results = results.where((rec) {
        if (rec['recordSource'] == 'doctor_issued' && rec['dentistId'] == doctorId.trim()) {
          return true;
        }
        return isDoctorAuthorizedForRecordMap(rec, doctorId: doctorId);
      }).toList();
    }
    return {
      'success': remoteSucceeded || _fallbackMedicalRecords.isNotEmpty,
      'records': results,
    };
  }

  /// Fetch medical records and prescriptions from Backend API / Supabase fallback
  Future<List<dynamic>> fetchMedicalRecords({String? patientId, String? doctorId}) async {
    final res = await fetchMedicalRecordsWithStatus(patientId: patientId, doctorId: doctorId);
    return List<dynamic>.from(res['records'] ?? const []);
  }

  /// Fetch patient records explicitly shared with a specific Doctor
  Future<List<Map<String, dynamic>>> fetchSharedRecordsForDoctor({
    required String doctorId,
    String? doctorUserId,
    String? doctorEmail,
    String? patientId,
  }) async {
    if (doctorId.trim().isEmpty && (doctorUserId == null || doctorUserId.trim().isEmpty) && (doctorEmail == null || doctorEmail.trim().isEmpty)) {
      return [];
    }

    String? resolvedDentistTableId;
    String? resolvedUserTableId;
    try {
      final client = Supabase.instance.client;
      final cleanId = doctorId.trim();
      final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
      if (uuidRegex.hasMatch(cleanId)) {
        final d = await client.from('dentists').select('id, user_id').or('id.eq.$cleanId,user_id.eq.$cleanId').maybeSingle();
        if (d != null) {
          resolvedDentistTableId = d['id']?.toString();
          resolvedUserTableId = d['user_id']?.toString();
        }
      }
    } catch (_) {}

    final allRecords = await fetchMedicalRecords(patientId: patientId);
    final authorizedList = <Map<String, dynamic>>[];

    for (final raw in allRecords) {
      if (raw is! Map) continue;
      final rec = formatMedicalRecordRow(Map<String, dynamic>.from(raw));
      final isAuth = isDoctorAuthorizedForRecordMap(
            rec,
            doctorId: doctorId,
            doctorUserId: doctorUserId ?? resolvedUserTableId,
            doctorEmail: doctorEmail,
          ) ||
          (resolvedDentistTableId != null &&
              isDoctorAuthorizedForRecordMap(
                rec,
                doctorId: resolvedDentistTableId,
                doctorUserId: resolvedUserTableId,
                doctorEmail: doctorEmail,
              ));

      if (isAuth) {
        authorizedList.add(rec);
      }
    }

    return authorizedList;
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String patientId,
    required String title,
    required String category,
    required String fileName,
    required String fileType,
    required int fileSize,
    String doctorName,
    String hospitalOrLabName,
    String recordDate,
    String captureSource,
    int pageCount,
  })? debugUploadDentalRecordOverride;

  /// Patient: Upload a new Health Record / Prescription / Medical Report with file validation & secure storage reference
  Future<Map<String, dynamic>> uploadPatientDentalRecord({
    required String patientId,
    required String patientName,
    required String title,
    required String category,
    String description = '',
    String doctorId = '',
    String doctorName = '',
    String referralId = '',
    String destinationClinicId = '',
    String hospitalOrLabName = '',
    String recordDate = '',
    String captureSource = 'file_upload',
    int pageCount = 1,
    required String fileName,
    required String fileType,
    required String mimeType,
    required int fileSize,
    required Uint8List fileBytes,
    void Function(double progress)? onProgress,
  }) async {
    final override = debugUploadDentalRecordOverride;
    if (override != null) {
      onProgress?.call(0.5);
      final r = await override(
        patientId: patientId,
        title: title,
        category: category,
        fileName: fileName,
        fileType: fileType,
        fileSize: fileSize,
        doctorName: doctorName,
        hospitalOrLabName: hospitalOrLabName,
        recordDate: recordDate,
        captureSource: captureSource,
        pageCount: pageCount,
      );
      onProgress?.call(1.0);
      return r;
    }

    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      return {'success': false, 'message': 'Record Name is required.'};
    }
    if (patientId.trim().isEmpty) {
      return {'success': false, 'message': 'Patient authentication is required to upload records.'};
    }
    if (!_allowedRecordCategories.contains(category)) {
      return {'success': false, 'message': 'Invalid record category.'};
    }

    String ext = fileType.trim().toLowerCase().replaceAll('.', '');
    if (ext.isEmpty && fileName.contains('.')) {
      ext = fileName.split('.').last.trim().toLowerCase();
    }
    if (!_allowedRecordExtensions.contains(ext)) {
      return {
        'success': false,
        'message': 'Unsupported file format. Only JPG, JPEG, PNG, and PDF files are supported.',
      };
    }
    if (fileSize <= 0 || fileBytes.isEmpty) {
      return {'success': false, 'message': 'Selected file cannot be empty.'};
    }
    if (fileBytes.length > _maxRecordFileSizeBytes || fileSize > _maxRecordFileSizeBytes) {
      return {'success': false, 'message': 'File size exceeds the 20 MB maximum limit.'};
    }

    onProgress?.call(0.2);

    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final safeFileName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final folder = (category == 'Dental X-ray' || category == 'X-Ray / Scan') ? 'xrays' : 'documents';
    String storageKey = '$folder/${DateTime.now().millisecondsSinceEpoch}_$safeFileName';
    String? storageBucket;

    // 1. Pre-flight check: refresh expiring access tokens before uploading PHI binary.
    final activeSession = SessionService().currentSession;
    if (activeSession != null &&
        (activeSession.isAccessTokenExpiringSoon(minRemaining: const Duration(seconds: 60)) ||
            (currentToken ?? '').trim().isEmpty)) {
      await SessionService().ensureAuthenticatedSession();
    } else if ((currentToken ?? '').trim().isEmpty) {
      await SessionService().ensureAuthenticatedSession();
    }

    // 2. Upload PHI binary via authoritative Edge Function POST /upload FIRST.
    bool uploadedToBucket = false;
    String? uploadFailureMessage;
    int? uploadStatusCode;
    final resolvedUploadMime = ext == 'pdf'
        ? 'application/pdf'
        : (ext == 'png' ? 'image/png' : 'image/jpeg');
    http.MediaType safeContentType;
    try {
      safeContentType = http.MediaType.parse(
        (mimeType.isNotEmpty && mimeType.contains('/')) ? mimeType : resolvedUploadMime,
      );
    } catch (_) {
      safeContentType = http.MediaType.parse(resolvedUploadMime);
    }

    Future<http.Response> sendMultipart(String token) async {
      final uploadUri = _prepareEdgeUri(Uri.parse(ApiConstants.upload));
      final request = http.MultipartRequest('POST', uploadUri);
      final edgeHeaders = _prepareEdgeHeaders(uploadUri, {'Authorization': 'Bearer $token'});
      if (edgeHeaders != null) {
        request.headers.addAll(edgeHeaders);
      }
      request.fields['folder'] = folder;
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: safeFileName,
          contentType: safeContentType,
        ),
      );
      final streamedResponse = await request.send().timeout(const Duration(seconds: 35));
      return http.Response.fromStream(streamedResponse);
    }

    try {
      final sentToken = (currentToken ?? '').trim();
      if (sentToken.isEmpty || sentToken.startsWith('sb_direct_')) {
        uploadFailureMessage = 'Please log in again to upload prescriptions and medical records.';
      } else {
        var response = await sendMultipart(sentToken);
        if (_isRetryableTokenAuthFailure(response.statusCode, response.body)) {
          final refreshed = await SessionService().refreshAccessTokenIfNeeded(force: true);
          if (refreshed != null &&
              refreshed.token.trim().isNotEmpty &&
              SessionService().lastRefreshOutcome == AuthRefreshOutcome.succeeded) {
            setAuthToken(refreshed.token.trim());
            response = await sendMultipart(refreshed.token.trim());
          }
        }
        uploadStatusCode = response.statusCode;
        if (response.statusCode == 200 || response.statusCode == 201) {
          final uploadData = jsonDecode(response.body);
          if (uploadData is Map) {
            if (uploadData['key'] != null && uploadData['key'].toString().isNotEmpty) {
              storageKey = uploadData['key'].toString();
            }
            if (uploadData['storageBucket'] != null && uploadData['storageBucket'].toString().isNotEmpty) {
              storageBucket = uploadData['storageBucket'].toString();
            } else {
              final returnedUrl = (uploadData['url'] ?? '').toString().toLowerCase();
              if (returnedUrl.contains('/dentaguru-storage/')) {
                storageBucket = 'dentaguru-storage';
              }
            }
          }
          uploadedToBucket = true;
        } else {
          try {
            final errData = jsonDecode(response.body);
            if (errData is Map && errData['message'] != null && errData['message'].toString().trim().isNotEmpty) {
              uploadFailureMessage = errData['message'].toString().trim();
            }
          } catch (_) {}
          uploadFailureMessage ??= 'Unable to upload file to secure storage (HTTP ${response.statusCode}).';
          debugPrint('Private PHI storage upload failed (${response.statusCode}): $uploadFailureMessage');
        }
      }
    } catch (e) {
      debugPrint('Private PHI storage upload notice: $e');
      uploadFailureMessage ??= 'Unable to upload file to secure storage. Please check your connection and try again.';
    }

    if (!uploadedToBucket) {
      return {
        'success': false,
        if (uploadStatusCode != null) 'statusCode': uploadStatusCode,
        'message': uploadFailureMessage ??
            'Unable to upload file to secure storage. Please check your connection and try again.',
      };
    }

    onProgress?.call(0.65);

    // Cache file bytes by storageKey for immediate authenticated viewing/downloading
    cacheRecordBytes(storageKey, fileBytes);

    final nowIso = DateTime.now().toIso8601String();
    final String recordType = (category == 'Dental X-ray' || category == 'X-Ray / Scan')
        ? 'xray'
        : (category == 'Prescription'
            ? 'prescription'
            : (category == 'Medical Report' || category == 'Lab Report'
                ? 'lab_report'
                : 'clinical_document'));
    final notesMeta = <String, dynamic>{
      'recordSource': 'patient_upload',
      'type': recordType,
      'title': cleanTitle,
      'category': category,
      'description': description.trim(),
      'subtitle': description.trim().isNotEmpty ? description.trim() : category,
      'patientId': resolvedPatientId,
      'patientName': patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
      if (doctorName.trim().isNotEmpty) 'doctorName': doctorName.trim(),
      if (hospitalOrLabName.trim().isNotEmpty) 'clinicName': hospitalOrLabName.trim(),
      if (hospitalOrLabName.trim().isNotEmpty) 'hospitalOrLabName': hospitalOrLabName.trim(),
      if (recordDate.trim().isNotEmpty) 'recordDate': recordDate.trim(),
      'captureSource': captureSource.trim().isNotEmpty ? captureSource.trim() : 'file_upload',
      'pageCount': pageCount < 1 ? 1 : pageCount,
      'fileName': fileName.trim(),
      'fileType': ext.toUpperCase(),
      'mimeType': mimeType.isNotEmpty
          ? mimeType
          : (ext == 'pdf' ? 'application/pdf' : 'image/${ext == 'jpg' ? 'jpeg' : ext}'),
      'fileSize': fileSize,
      'storageKey': storageKey,
      'storageProvider': 'supabase',
      'uploadedAt': nowIso,
      'updatedAt': nowIso,
      'sharedWith': <Map<String, dynamic>>[],
    };

    // 2. Save metadata + storageKey via authoritative Express POST /records
    // (Direct Supabase medical_records INSERT is revoked under Migration 09).
    try {
      final response = await _httpPost(
        Uri.parse(ApiConstants.records),
        headers: _headers,
        body: jsonEncode({
          'patientId': resolvedPatientId,
          'patientName': patientName.trim(),
          'recordSource': 'patient_upload',
          'type': notesMeta['type'],
          'title': cleanTitle,
          'category': category,
          'description': description.trim(),
          if (doctorId.trim().isNotEmpty) 'dentistId': doctorId.trim(),
          if (doctorName.trim().isNotEmpty) 'doctorName': doctorName.trim(),
          if (referralId.trim().isNotEmpty) 'referralId': referralId.trim(),
          if (destinationClinicId.trim().isNotEmpty) 'clinicId': destinationClinicId.trim(),
          if (hospitalOrLabName.trim().isNotEmpty) 'clinicName': hospitalOrLabName.trim(),
          if (hospitalOrLabName.trim().isNotEmpty) 'hospitalOrLabName': hospitalOrLabName.trim(),
          if (recordDate.trim().isNotEmpty) 'recordDate': recordDate.trim(),
          'captureSource': notesMeta['captureSource'],
          'pageCount': notesMeta['pageCount'],
          'fileName': fileName.trim(),
          'fileType': ext.toUpperCase(),
          'mimeType': notesMeta['mimeType'],
          'fileSize': fileSize,
          'storageKey': storageKey,
          if (storageBucket != null && storageBucket.isNotEmpty) 'storageBucket': storageBucket,
        }),
      ).timeout(const Duration(seconds: 35));

      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      if ((response.statusCode == 200 || response.statusCode == 201) &&
          decoded is Map &&
          decoded['success'] == true &&
          decoded['record'] is Map) {
        onProgress?.call(1.0);
        final formatted = formatMedicalRecordRow(Map<String, dynamic>.from(decoded['record']));
        _fallbackMedicalRecords.removeWhere((r) => r['id'] == formatted['id']);
        _fallbackMedicalRecords.insert(0, formatted);
        return {
          'success': true,
          'message': 'Health record uploaded successfully.',
          'record': formatted,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (decoded is Map ? decoded['message']?.toString() : null) ??
            'Failed to save health record (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('Upload medical record API error: $e');
      return {
        'success': false,
        'message': 'Unable to save health record right now. Please check your connection and try again.',
      };
    }
  }

  static Future<Map<String, dynamic>> Function(String referralId)?
      debugFetchReferralAttachmentsOverride;

  /// Fetch authorized medical attachments associated with a specific referral (`GET /referrals/:referralId/attachments`)
  Future<Map<String, dynamic>> fetchReferralAttachments(String referralId) async {
    final cleanId = referralId.trim();
    if (cleanId.isEmpty) {
      return {'success': true, 'attachments': <Map<String, dynamic>>[], 'count': 0};
    }
    final override = debugFetchReferralAttachmentsOverride;
    if (override != null) {
      return override(cleanId);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$cleanId/attachments'));
      final response = await _httpGet(url, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'attachments': <Map<String, dynamic>>[],
        'message': (decoded is Map ? decoded['message']?.toString() : null) ??
            'Failed to load referral attachments.',
      };
    } catch (e) {
      debugPrint('fetchReferralAttachments error: $e');
      return {
        'success': false,
        'attachments': <Map<String, dynamic>>[],
        'message': 'Unable to load referral attachments right now.',
      };
    }
  }

  /// Patient: Edit record details (Record Name, Category, Description) — Patient Owner Only
  Future<Map<String, dynamic>> updatePatientDentalRecord({
    required String recordId,
    required String patientId,
    required String title,
    required String category,
    required String description,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      return {'success': false, 'message': 'Record Name cannot be empty.'};
    }
    if (!_allowedRecordCategories.contains(category)) {
      return {'success': false, 'message': 'Invalid record category.'};
    }

    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final nowIso = DateTime.now().toIso8601String();

    // 1. Primary: Authenticated Express Backend API (enforces JWT ownership & bypasses strict RLS via service_role)
    try {
      final url = Uri.parse('${ApiConstants.records}/$recordId');
      final response = await _httpPut(
        url,
        headers: _headers,
        body: jsonEncode({
          'title': cleanTitle,
          'category': category,
          'description': description.trim(),
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        final rec = decoded['record'] is Map ? Map<String, dynamic>.from(decoded['record'] as Map) : null;
        if (rec != null) {
          final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
          if (idx != -1) _fallbackMedicalRecords[idx] = rec;
        }
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to update record.',
        };
      }
    } catch (e) {
      debugPrint('Express updatePatientDentalRecord notice: $e');
    }

    // 2. Fallback in-memory check (unit/offline test environments)
    final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
    if (idx != -1) {
      final existing = _fallbackMedicalRecords[idx];
      final ownerId = (existing['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
        return {
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: Only the patient owner can edit this record.',
        };
      }
      final updated = Map<String, dynamic>.from(existing);
      updated['title'] = cleanTitle;
      updated['category'] = category;
      updated['description'] = description.trim();
      updated['subtitle'] = description.trim().isNotEmpty ? description.trim() : category;
      updated['type'] = category == 'Dental X-ray'
          ? 'xray'
          : (category == 'Prescription' ? 'prescription' : 'document');
      updated['updatedAt'] = nowIso;
      _fallbackMedicalRecords[idx] = updated;
      return {
        'success': true,
        'message': 'Record details updated successfully.',
        'record': updated,
      };
    }

    return {'success': false, 'message': 'Record not found.'};
  }

  /// Patient: Delete a Dental Health Record — Patient Owner Only
  Future<Map<String, dynamic>> deletePatientDentalRecord({
    required String recordId,
    required String patientId,
  }) async {
    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();

    // 1. Primary: Authenticated Express Backend API (enforces JWT ownership & cascades storage cleanup via service_role)
    try {
      final url = Uri.parse('${ApiConstants.records}/$recordId');
      final response = await _httpDelete(url, headers: _headers).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        _fallbackMedicalRecords.removeWhere((r) => r['id']?.toString() == recordId);
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to delete record.',
        };
      }
    } catch (e) {
      debugPrint('Express deletePatientDentalRecord notice: $e');
    }

    // 2. Fallback in-memory check & delete
    final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
    if (idx != -1) {
      final existing = _fallbackMedicalRecords[idx];
      final ownerId = (existing['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
        return {
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: Only the patient owner can delete this record.',
        };
      }
      final storageKey = (existing['storageKey'] ?? '').toString();
      if (storageKey.isNotEmpty) {
        _recordBytesCache.remove(storageKey);
      }
      _fallbackMedicalRecords.removeAt(idx);
      return {'success': true, 'message': 'Health record deleted.'};
    }

    return {'success': false, 'message': 'Record not found.'};
  }

  /// Patient: Share one or multiple Dental Health Records with a Favourite Doctor
  Future<Map<String, dynamic>> shareDentalRecordsWithDoctor({
    required String patientId,
    required String patientName,
    required List<String> recordIds,
    required String doctorId,
    String? doctorUserId,
    String? doctorEmail,
    required String doctorName,
    String? doctorSpecialty,
    String? doctorClinic,
  }) async {
    if (recordIds.isEmpty) {
      return {'success': false, 'message': 'Please select at least one record to share.'};
    }
    if (doctorId.trim().isEmpty && (doctorUserId == null || doctorUserId.trim().isEmpty)) {
      return {'success': false, 'message': 'Please select a doctor to share records with.'};
    }

    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final sharedAt = DateTime.now().toIso8601String();

    String effectiveDocId = doctorId.trim();
    String effectiveDocUserId = (doctorUserId ?? '').trim();

    // 1. Primary: Authenticated Express Backend API (persists share metadata & dispatches RECORD_SHARED notification server-side)
    try {
      final url = Uri.parse('${ApiConstants.records}/share');
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode({
          'patientId': resolvedPatientId,
          'patientName': patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
          'recordIds': recordIds,
          'doctorId': effectiveDocId,
          if (effectiveDocUserId.isNotEmpty) 'doctorUserId': effectiveDocUserId,
          if (doctorEmail != null && doctorEmail.trim().isNotEmpty) 'doctorEmail': doctorEmail.trim().toLowerCase(),
          'doctorName': doctorName.trim().isNotEmpty ? doctorName.trim() : 'Doctor',
          if (doctorSpecialty != null && doctorSpecialty.trim().isNotEmpty) 'doctorSpecialty': doctorSpecialty.trim(),
          if (doctorClinic != null && doctorClinic.trim().isNotEmpty) 'doctorClinic': doctorClinic.trim(),
        }),
      ).timeout(const Duration(seconds: 35));

      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        final rawRecords = decoded['records'];
        if (rawRecords is List) {
          for (final item in rawRecords) {
            if (item is Map) {
              final recMap = Map<String, dynamic>.from(item);
              final recId = recMap['id']?.toString() ?? '';
              final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recId);
              if (idx != -1) _fallbackMedicalRecords[idx] = recMap;
            }
          }
        }
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to share selected records.',
        };
      }
    } catch (e) {
      debugPrint('Express shareDentalRecordsWithDoctor notice: $e');
    }

    // 2. Offline / unit-test in-memory fallback (never performs direct client notifications INSERT)
    final shareEntry = <String, dynamic>{
      'doctorId': effectiveDocId,
      'doctorUserId': effectiveDocUserId,
      'doctorEmail': (doctorEmail ?? '').trim().toLowerCase(),
      'doctorName': doctorName.trim().isNotEmpty ? doctorName.trim() : 'Doctor',
      'doctorSpecialty': (doctorSpecialty ?? 'General Dentistry').trim(),
      'doctorClinic': (doctorClinic ?? '').trim(),
      'sharedByPatientId': resolvedPatientId,
      'sharedByPatientName': patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
      'sharedAt': sharedAt,
    };

    final updatedList = <Map<String, dynamic>>[];

    for (final recId in recordIds) {
      final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recId);
      if (idx != -1) {
        final existing = _fallbackMedicalRecords[idx];
        final ownerId = (existing['patientId'] ?? '').toString();
        if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
          return {
            'success': false,
            'statusCode': 403,
            'message': 'Access Denied: You can only share your own health records.',
          };
        }
        final updated = Map<String, dynamic>.from(existing);
        final List<Map<String, dynamic>> currentShares = [];
        if (updated['sharedWith'] is List) {
          for (final s in (updated['sharedWith'] as List)) {
            if (s is Map) {
              final sDocId = (s['doctorId'] ?? '').toString().toLowerCase();
              final sUserId = (s['doctorUserId'] ?? '').toString().toLowerCase();
              final matchesTarget = (effectiveDocId.isNotEmpty && (sDocId == effectiveDocId.toLowerCase() || sUserId == effectiveDocId.toLowerCase())) ||
                  (effectiveDocUserId.isNotEmpty && (sDocId == effectiveDocUserId.toLowerCase() || sUserId == effectiveDocUserId.toLowerCase()));
              if (!matchesTarget) {
                currentShares.add(Map<String, dynamic>.from(s));
              }
            }
          }
        }
        currentShares.add(shareEntry);
        updated['sharedWith'] = currentShares;
        updated['updatedAt'] = sharedAt;
        _fallbackMedicalRecords[idx] = updated;
        updatedList.add(updated);
      }
    }

    return {
      'success': updatedList.isNotEmpty,
      'message': updatedList.isNotEmpty
          ? 'Shared ${updatedList.length} record(s) with $doctorName.'
          : 'Could not share selected records.',
      'records': updatedList,
    };
  }

  /// Patient: Revoke a Doctor's sharing permission for a Dental Health Record
  Future<Map<String, dynamic>> revokeDentalRecordShare({
    required String recordId,
    required String patientId,
    required String doctorId,
  }) async {
    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final cleanDocId = doctorId.trim().toLowerCase();
    final nowIso = DateTime.now().toIso8601String();

    // 1. Primary: Authenticated Express Backend API
    try {
      final url = Uri.parse('${ApiConstants.records}/$recordId/revoke-share');
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode({'doctorId': doctorId.trim()}),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        final rec = decoded['record'] is Map ? Map<String, dynamic>.from(decoded['record'] as Map) : null;
        if (rec != null) {
          final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
          if (idx != -1) _fallbackMedicalRecords[idx] = rec;
        }
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to revoke sharing permission.',
        };
      }
    } catch (e) {
      debugPrint('Express revokeDentalRecordShare notice: $e');
    }

    final targetDocIds = <String>{cleanDocId};

    // 2. Fallback in-memory revoke
    final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
    if (idx != -1) {
      final existing = _fallbackMedicalRecords[idx];
      final ownerId = (existing['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
        return {
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: Only the patient owner can revoke sharing permissions.',
        };
      }
      final updated = Map<String, dynamic>.from(existing);
      final List<Map<String, dynamic>> remainingShares = [];
      if (updated['sharedWith'] is List) {
        for (final s in (updated['sharedWith'] as List)) {
          if (s is Map) {
            final sDocId = (s['doctorId'] ?? '').toString().trim().toLowerCase();
            final sUserId = (s['doctorUserId'] ?? '').toString().trim().toLowerCase();
            final sEmail = (s['doctorEmail'] ?? '').toString().trim().toLowerCase();
            if (!targetDocIds.contains(sDocId) && !targetDocIds.contains(sUserId) && !targetDocIds.contains(sEmail)) {
              remainingShares.add(Map<String, dynamic>.from(s));
            }
          }
        }
      }
      updated['sharedWith'] = remainingShares;
      updated['updatedAt'] = nowIso;
      _fallbackMedicalRecords[idx] = updated;
      return {
        'success': true,
        'message': 'Sharing permission revoked.',
        'record': updated,
      };
    }

    return {'success': false, 'message': 'Record not found.'};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String patientId,
    required String patientName,
    required List<String> recordIds,
    required List<Map<String, dynamic>> clinics,
    required bool consentConfirmed,
  })? debugShareRecordsWithClinicsOverride;

  /// Patient: Share one or multiple Health Records with one or multiple Favourite Clinics
  Future<Map<String, dynamic>> shareDentalRecordsWithClinics({
    required String patientId,
    required String patientName,
    required List<String> recordIds,
    required List<Map<String, dynamic>> clinics,
    bool consentConfirmed = true,
  }) async {
    if (!consentConfirmed) {
      return {
        'success': false,
        'statusCode': 400,
        'code': 'PATIENT_CONSENT_REQUIRED',
        'message': 'Explicit patient consent is required before sharing health records with a clinic.',
      };
    }
    if (clinics.isEmpty) {
      return {'success': false, 'message': 'Please select at least one Favourite Clinic.'};
    }
    if (recordIds.isEmpty) {
      return {'success': false, 'message': 'Please select at least one record to share.'};
    }

    final override = debugShareRecordsWithClinicsOverride;
    if (override != null) {
      return override(
        patientId: patientId,
        patientName: patientName,
        recordIds: recordIds,
        clinics: clinics,
        consentConfirmed: consentConfirmed,
      );
    }

    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final sharedAt = DateTime.now().toIso8601String();

    // 1. Primary: Authenticated Express Backend API
    try {
      final url = Uri.parse('${ApiConstants.records}/share-clinic');
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({
          'patientId': resolvedPatientId,
          'patientName': patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
          'recordIds': recordIds,
          'clinics': clinics,
          'consentConfirmed': consentConfirmed,
        }),
      ).timeout(const Duration(seconds: 35));

      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        final rawRecords = decoded['records'];
        if (rawRecords is List) {
          for (final item in rawRecords) {
            if (item is Map) {
              final recMap = formatMedicalRecordRow(Map<String, dynamic>.from(item));
              final recId = recMap['id']?.toString() ?? '';
              final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recId);
              if (idx != -1) _fallbackMedicalRecords[idx] = recMap;
            }
          }
        }
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to share records with clinic.',
        };
      }
    } catch (e) {
      debugPrint('Express shareDentalRecordsWithClinics notice: $e');
    }

    // 2. Offline / unit-test in-memory fallback (strictly keeps Clinic grants separate from Doctor grants)
    final updatedList = <Map<String, dynamic>>[];
    for (final recId in recordIds) {
      final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recId);
      if (idx == -1) continue;
      final existing = _fallbackMedicalRecords[idx];
      final ownerId = (existing['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
        return {
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: You can only share your own health records.',
        };
      }
      final updated = Map<String, dynamic>.from(existing);
      final List<Map<String, dynamic>> currentClinicShares = [];
      if (updated['sharedWithClinics'] is List) {
        for (final s in (updated['sharedWithClinics'] as List)) {
          if (s is Map) currentClinicShares.add(Map<String, dynamic>.from(s));
        }
      }
      final List<Map<String, dynamic>> auditLog = [];
      if (updated['shareAuditLog'] is List) {
        for (final a in (updated['shareAuditLog'] as List)) {
          if (a is Map) auditLog.add(Map<String, dynamic>.from(a));
        }
      }
      for (final clinic in clinics) {
        final cId = (clinic['clinicId'] ?? clinic['id'] ?? '').toString().trim();
        final cUid = (clinic['clinicUserId'] ?? clinic['userId'] ?? '').toString().trim();
        final cEmail = (clinic['clinicEmail'] ?? clinic['email'] ?? '').toString().trim().toLowerCase();
        final cName = (clinic['clinicName'] ?? clinic['name'] ?? 'Clinic').toString().trim();
        final cLoc = (clinic['clinicLocation'] ?? clinic['location'] ?? '').toString().trim();
        if (cId.isEmpty && cUid.isEmpty) continue;

        currentClinicShares.removeWhere((s) {
          final sId = (s['clinicId'] ?? '').toString().trim().toLowerCase();
          final sUid = (s['clinicUserId'] ?? '').toString().trim().toLowerCase();
          return (cId.isNotEmpty && (sId == cId.toLowerCase() || sUid == cId.toLowerCase())) ||
              (cUid.isNotEmpty && (sId == cUid.toLowerCase() || sUid == cUid.toLowerCase()));
        });
        currentClinicShares.add({
          'clinicId': cId.isNotEmpty ? cId : cUid,
          'clinicUserId': cUid,
          'clinicEmail': cEmail,
          'clinicName': cName.isNotEmpty ? cName : 'Clinic',
          'clinicLocation': cLoc,
          'sharedByPatientId': resolvedPatientId,
          'sharedByPatientName': patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
          'consentConfirmed': true,
          'sharedAt': sharedAt,
        });
        auditLog.add({
          'action': 'SHARE_CLINIC',
          'recipientType': 'clinic',
          'recipientId': cId.isNotEmpty ? cId : cUid,
          'recipientName': cName.isNotEmpty ? cName : 'Clinic',
          'patientId': resolvedPatientId,
          'consentConfirmed': true,
          'timestamp': sharedAt,
        });
      }
      updated['sharedWithClinics'] = currentClinicShares;
      updated['shareAuditLog'] = auditLog;
      updated['updatedAt'] = sharedAt;
      _fallbackMedicalRecords[idx] = updated;
      updatedList.add(updated);
    }

    final clinicSummary = clinics.length == 1
        ? (clinics.first['clinicName'] ?? clinics.first['name'] ?? 'Clinic').toString()
        : '${clinics.length} clinics';
    return {
      'success': updatedList.isNotEmpty,
      'message': updatedList.isNotEmpty
          ? 'Shared ${updatedList.length} record(s) with $clinicSummary.'
          : 'Could not share selected records with clinic.',
      'records': updatedList,
    };
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String recordId,
    required String patientId,
    required String clinicId,
  })? debugRevokeClinicRecordShareOverride;

  /// Patient: Revoke a Clinic's sharing permission for a Health Record (never affects Doctor grants)
  Future<Map<String, dynamic>> revokeClinicRecordShare({
    required String recordId,
    required String patientId,
    required String clinicId,
  }) async {
    final override = debugRevokeClinicRecordShareOverride;
    if (override != null) {
      return override(recordId: recordId, patientId: patientId, clinicId: clinicId);
    }

    final resolvedPatientId = (await _resolvePatientUuid(patientId)) ?? patientId.trim();
    final cleanClinicId = clinicId.trim().toLowerCase();
    final nowIso = DateTime.now().toIso8601String();

    // 1. Primary: Authenticated Express Backend API
    try {
      final url = Uri.parse('${ApiConstants.records}/$recordId/revoke-clinic-share');
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({'clinicId': clinicId.trim()}),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        final rec = decoded['record'] is Map
            ? formatMedicalRecordRow(Map<String, dynamic>.from(decoded['record'] as Map))
            : null;
        if (rec != null) {
          final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
          if (idx != -1) _fallbackMedicalRecords[idx] = rec;
        }
        return Map<String, dynamic>.from(decoded);
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (decoded is Map ? decoded['message']?.toString() : null) ?? 'Failed to revoke clinic sharing permission.',
        };
      }
    } catch (e) {
      debugPrint('Express revokeClinicRecordShare notice: $e');
    }

    // 2. Offline / unit-test fallback
    final idx = _fallbackMedicalRecords.indexWhere((r) => r['id']?.toString() == recordId);
    if (idx != -1) {
      final existing = _fallbackMedicalRecords[idx];
      final ownerId = (existing['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && ownerId != resolvedPatientId && ownerId != patientId.trim()) {
        return {
          'success': false,
          'statusCode': 403,
          'message': 'Access Denied: Only the patient owner can revoke clinic sharing permissions.',
        };
      }
      final updated = Map<String, dynamic>.from(existing);
      final List<Map<String, dynamic>> remainingShares = [];
      if (updated['sharedWithClinics'] is List) {
        for (final s in (updated['sharedWithClinics'] as List)) {
          if (s is Map) {
            final sCId = (s['clinicId'] ?? '').toString().trim().toLowerCase();
            final sUid = (s['clinicUserId'] ?? '').toString().trim().toLowerCase();
            final sEmail = (s['clinicEmail'] ?? '').toString().trim().toLowerCase();
            if (sCId != cleanClinicId && sUid != cleanClinicId && sEmail != cleanClinicId) {
              remainingShares.add(Map<String, dynamic>.from(s));
            }
          }
        }
      }
      updated['sharedWithClinics'] = remainingShares;
      final List<Map<String, dynamic>> auditLog = [];
      if (updated['shareAuditLog'] is List) {
        for (final a in (updated['shareAuditLog'] as List)) {
          if (a is Map) auditLog.add(Map<String, dynamic>.from(a));
        }
      }
      auditLog.add({
        'action': 'REVOKE_CLINIC',
        'recipientType': 'clinic',
        'recipientId': clinicId.trim(),
        'patientId': resolvedPatientId,
        'timestamp': nowIso,
      });
      updated['shareAuditLog'] = auditLog;
      updated['updatedAt'] = nowIso;
      _fallbackMedicalRecords[idx] = updated;
      return {
        'success': true,
        'message': 'Clinic sharing permission revoked.',
        'record': updated,
      };
    }

    return {'success': false, 'message': 'Record not found.'};
  }

  /// Verify access & retrieve authorized file bytes / signed URL for View & Download
  /// Enforces Patient Ownership OR Explicit Doctor Sharing Permission
  Future<Map<String, dynamic>> getAuthorizedRecordAccess({
    required String recordId,
    required String requesterId,
    required String requesterRole,
    String? doctorUserId,
    String? doctorEmail,
  }) async {
    if (requesterId.trim().isEmpty && (doctorUserId == null || doctorUserId.trim().isEmpty) && (doctorEmail == null || doctorEmail.trim().isEmpty)) {
      return {
        'success': false,
        'authorized': false,
        'statusCode': 401,
        'message': 'Authentication required to access this record.',
      };
    }

    // 1. Authoritative Edge Function RBAC signed-URL path (supports private `medical-records-phi` + legacy dual-bucket fallback)
    final token = currentToken;
    if (token != null && token.isNotEmpty && !token.startsWith('sb_direct_')) {
      try {
        final edgeAccess = await fetchRecordFileAccess(recordId);
        if (edgeAccess['success'] == true && edgeAccess['authorized'] == true) {
          final edgeRecord = edgeAccess['record'] is Map
              ? Map<String, dynamic>.from(edgeAccess['record'] as Map)
              : null;
          final key = (edgeRecord?['storageKey'] ?? '').toString().trim();
          final cached = key.isNotEmpty ? getCachedRecordBytes(key) : null;
          return {
            'success': true,
            'authorized': true,
            if (edgeRecord != null) 'record': edgeRecord,
            if (cached != null) 'fileBytes': cached,
            if (cached != null) 'bytes': cached,
            if ((edgeAccess['signedUrl'] ?? '').toString().isNotEmpty)
              'signedUrl': edgeAccess['signedUrl'].toString(),
          };
        }
        if (edgeAccess['statusCode'] == 401 || edgeAccess['statusCode'] == 403 || edgeAccess['statusCode'] == 404) {
          return edgeAccess;
        }
      } catch (_) {}
    }

    Map<String, dynamic>? targetRecord;
    try {
      final client = Supabase.instance.client;
      final row = await client
          .from('medical_records')
          .select('*, patient:users!patient_id(id, name, email, phone)')
          .eq('id', recordId)
          .maybeSingle();
      if (row != null) {
        targetRecord = formatMedicalRecordRow(Map<String, dynamic>.from(row));
      }
    } catch (_) {
      try {
        final client = Supabase.instance.client;
        final row = await client.from('medical_records').select('*').eq('id', recordId).maybeSingle();
        if (row != null) {
          targetRecord = formatMedicalRecordRow(Map<String, dynamic>.from(row));
        }
      } catch (_) {}
    }

    targetRecord ??= _fallbackMedicalRecords
        .where((r) => r['id']?.toString() == recordId)
        .map((r) => formatMedicalRecordRow(r))
        .firstOrNull;

    if (targetRecord == null) {
      return {
        'success': false,
        'authorized': false,
        'statusCode': 404,
        'message': 'Health record not found.',
      };
    }

    final roleLower = requesterRole.trim().toLowerCase();
    bool isAuthorized = false;

    if (roleLower == 'patient') {
      final resolvedRequester = (await _resolvePatientUuid(requesterId)) ?? requesterId.trim();
      final ownerId = (targetRecord['patientId'] ?? '').toString();
      if (ownerId.isNotEmpty && (ownerId == resolvedRequester || ownerId == requesterId.trim())) {
        isAuthorized = true;
      }
    } else if (roleLower == 'dentist' || roleLower == 'doctor') {
      String? resolvedDentistTableId;
      String? resolvedUserTableId;
      try {
        final client = Supabase.instance.client;
        final cleanId = requesterId.trim();
        final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
        if (uuidRegex.hasMatch(cleanId)) {
          final d = await client.from('dentists').select('id, user_id').or('id.eq.$cleanId,user_id.eq.$cleanId').maybeSingle();
          if (d != null) {
            resolvedDentistTableId = d['id']?.toString();
            resolvedUserTableId = d['user_id']?.toString();
          }
        }
      } catch (_) {}

      isAuthorized = isDoctorAuthorizedForRecordMap(
            targetRecord,
            doctorId: requesterId,
            doctorUserId: doctorUserId ?? resolvedUserTableId,
            doctorEmail: doctorEmail,
          ) ||
          (resolvedDentistTableId != null &&
              isDoctorAuthorizedForRecordMap(
                targetRecord,
                doctorId: resolvedDentistTableId,
                doctorUserId: resolvedUserTableId,
                doctorEmail: doctorEmail,
              ));
    } else if (roleLower == 'clinic' || roleLower == 'clinic_admin' || roleLower == 'clinic_manager') {
      isAuthorized = isClinicAuthorizedForRecordMap(
        targetRecord,
        clinicId: requesterId,
        clinicUserId: doctorUserId,
        clinicEmail: doctorEmail,
      );
    }

    if (!isAuthorized) {
      return {
        'success': false,
        'authorized': false,
        'statusCode': 403,
        'message': 'Access Denied: You do not have permission to view or download this health record.',
      };
    }

    final storageKey = (targetRecord['storageKey'] ?? '').toString();
    Uint8List? fileBytes = getCachedRecordBytes(storageKey);
    String signedUrl = '';

    if (fileBytes == null && storageKey.isNotEmpty) {
      if (storageKey.startsWith('http://') || storageKey.startsWith('https://')) {
        signedUrl = storageKey;
      } else {
        try {
          final downloaded = await Supabase.instance.client.storage.from('dentaguru-storage').download(storageKey);
          if (downloaded.isNotEmpty) {
            fileBytes = downloaded;
            cacheRecordBytes(storageKey, downloaded);
          }
        } catch (e) {
          debugPrint('Storage download notice: $e');
        }
        if (fileBytes == null) {
          try {
            final cleanKey = storageKey.replaceFirst(RegExp(r'^/+'), '');
            final publicUrl = Supabase.instance.client.storage
                .from('dentaguru-storage')
                .getPublicUrl(cleanKey)
                .trim();
            if (publicUrl.isNotEmpty) {
              signedUrl = publicUrl;
            }
          } catch (e) {
            debugPrint('Storage URL resolution notice: $e');
          }
        }
      }
    }

    return {
      'success': true,
      'authorized': true,
      'statusCode': 200,
      'record': targetRecord,
      'bytes': fileBytes,
      'fileBytes': fileBytes,
      if (signedUrl.isNotEmpty) 'signedUrl': signedUrl,
    };
  }

  /// Create a new multi-specialty medical record / E-Prescription for a patient via Backend API & Supabase DB
  Future<Map<String, dynamic>> createMedicalRecord({
    required String patientId,
    required String type, // 'prescription', 'xray', 'chart'
    required String title,
    required String subtitle,
    required String doctorName,
    required String clinicName,
    required List<Map<String, dynamic>> items,
    String? patientName,
    String? dentistId,
    String? appointmentId,
    String? specialty,
    String? department,
    String? diagnosis,
    String? symptoms,
    Map<String, dynamic>? clinicalSections,
    String? followUpDate,
    String? instructions,
    String? doctorQualification,
    bool approvedByDoctor = true,
  }) async {
    // 1. Authoritative Express backend API (resolves doctor specialization, UUIDs & appointment link;
    // direct Supabase medical_records INSERT is revoked under Migration 09).
    try {
      final url = Uri.parse(ApiConstants.records);
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode({
          'patientId': patientId,
          if (patientName != null && patientName.trim().isNotEmpty) 'patientName': patientName.trim(),
          if (dentistId != null && dentistId.trim().isNotEmpty) 'dentistId': dentistId.trim(),
          if (appointmentId != null && appointmentId.trim().isNotEmpty) 'appointmentId': appointmentId.trim(),
          'recordSource': 'doctor_issued',
          'type': type,
          'category': type == 'xray' ? 'Dental X-ray' : (type == 'prescription' ? 'Prescription' : 'Other'),
          'title': title,
          'subtitle': subtitle,
          'doctorName': doctorName,
          'clinicName': clinicName,
          if (specialty != null && specialty.trim().isNotEmpty) 'specialty': specialty.trim(),
          if (department != null && department.trim().isNotEmpty) 'department': department.trim(),
          if (diagnosis != null && diagnosis.trim().isNotEmpty) 'diagnosis': diagnosis.trim(),
          if (symptoms != null && symptoms.trim().isNotEmpty) 'symptoms': symptoms.trim(),
          if (clinicalSections != null && clinicalSections.isNotEmpty) 'clinicalSections': clinicalSections,
          if (followUpDate != null && followUpDate.trim().isNotEmpty) 'followUpDate': followUpDate.trim(),
          if (instructions != null && instructions.trim().isNotEmpty) 'instructions': instructions.trim(),
          if (doctorQualification != null && doctorQualification.trim().isNotEmpty)
            'doctorQualification': doctorQualification.trim(),
          'approvedByDoctor': approvedByDoctor,
          'items': items,
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      if ((response.statusCode == 200 || response.statusCode == 201) &&
          decoded is Map<String, dynamic> &&
          decoded['success'] == true) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (decoded is Map ? decoded['message']?.toString() : null) ??
            'Failed to create medical record (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('Create medical record API notice: $e');
      return {
        'success': false,
        'message': 'Unable to create medical record right now. Please check your connection and try again.',
      };
    }
  }

  /// Fetch dynamic specialty clinical config (triage categories & prescription schema) for a specialty or doctor.
  Future<Map<String, dynamic>?> fetchSpecialtyClinicalConfig({
    String? specialty,
    String? doctorId,
  }) async {
    try {
      final params = <String, String>{};
      if (specialty != null && specialty.trim().isNotEmpty) params['specialty'] = specialty.trim();
      if (doctorId != null && doctorId.trim().isNotEmpty) params['doctorId'] = doctorId.trim();
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/specialties/clinical-config'))
          .replace(queryParameters: params.isNotEmpty ? params : null);
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['success'] == true) {
          return decoded;
        }
      }
    } catch (e) {
      debugPrint('Fetch specialty clinical config notice: $e');
    }
    return null;
  }

  /// Run multi-specialty AI Health Triage analysis on the backend.
  Future<Map<String, dynamic>?> analyzeAiTriage({
    String? specialty,
    String? doctorId,
    required String category,
    required String symptoms,
    required String severity,
    required String duration,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/triage/analyze'));
      final response = await http
          .post(
            uri,
            headers: _headers,
            body: jsonEncode({
              if (specialty != null && specialty.trim().isNotEmpty) 'specialty': specialty.trim(),
              if (doctorId != null && doctorId.trim().isNotEmpty) 'doctorId': doctorId.trim(),
              'category': category,
              'symptoms': symptoms,
              'severity': severity,
              'duration': duration,
            }),
          )
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['success'] == true) {
          return decoded;
        }
      }
    } catch (e) {
      debugPrint('AI triage analyze API notice: $e');
    }
    return null;
  }

  /// Patient: Create a new Multi-Specialty Consultation / Triage Request
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      debugCreateProblemRequestOverride;

  Future<Map<String, dynamic>> createProblemRequest({
    required String problemCategory,
    required String problemDescription,
    String? specialty,
    String? symptoms,
    String? preferredLocation,
    List<String>? attachments,
    String? patientName,
    String? patientPhone,
    String? city,
    String? pincode,
    String? state,
    String? preferredDoctorId,
    String? preferredDoctorName,
    String? preferredDoctorClinic,
    String? referringDentistId,
    String? referringDentistName,
    String? escalationType,
  }) async {
    final Map<String, dynamic> expressPayload = {
      'problemCategory': problemCategory,
      'problemDescription': problemDescription,
      if (specialty != null && specialty.trim().isNotEmpty) 'specialty': specialty.trim(),
      if (escalationType != null && escalationType.trim().isNotEmpty) 'escalationType': escalationType.trim(),
      if (symptoms != null) 'symptoms': symptoms,
      if (preferredLocation != null) 'preferredLocation': preferredLocation,
      if (attachments != null) 'attachments': attachments,
      if (patientName != null) 'patientName': patientName,
      if (patientPhone != null) 'patientPhone': patientPhone,
      if (city != null) 'city': city,
      if (pincode != null) 'pincode': pincode,
      if (state != null) 'state': state,
      if (preferredDoctorId != null && preferredDoctorId.trim().isNotEmpty)
        'preferredDoctorId': preferredDoctorId.trim(),
      if (preferredDoctorName != null && preferredDoctorName.trim().isNotEmpty)
        'preferredDoctorName': preferredDoctorName.trim(),
      if (preferredDoctorClinic != null && preferredDoctorClinic.trim().isNotEmpty)
        'preferredDoctorClinic': preferredDoctorClinic.trim(),
      if (referringDentistId != null && referringDentistId.trim().isNotEmpty)
        'referringDentistId': referringDentistId.trim(),
      if (referringDentistName != null && referringDentistName.trim().isNotEmpty)
        'referringDentistName': referringDentistName.trim(),
    };

    if (debugCreateProblemRequestOverride != null) {
      return debugCreateProblemRequestOverride!(expressPayload);
    }

    // 1. Primary: Authenticated Express Backend API (enforces RLS-safe service_role write + direct-doctor preservation + notifications)
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/problem-requests'));
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode(expressPayload),
      ).timeout(const Duration(seconds: 35));

      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        final resultMap = Map<String, dynamic>.from(decoded);
        if (response.statusCode == 200 || response.statusCode == 201) {
          return resultMap;
        }
        if (response.statusCode == 400 ||
            response.statusCode == 401 ||
            response.statusCode == 403 ||
            response.statusCode == 409) {
          return {
            ...resultMap,
            'success': false,
            'statusCode': response.statusCode,
          };
        }
      }
    } catch (e) {
      debugPrint('Express createProblemRequest notice: $e');
    }

    // Direct Supabase patient_problem_requests INSERT fallback removed:
    // Migration 09 revokes client INSERT privileges; Express POST /patient/problem-requests is authoritative.
    return {
      'success': false,
      'message': 'Failed to submit problem request. Please check your connection and try again.',
    };
  }

  bool _lastFetchPatientProblemRequestsSucceeded = false;
  bool get lastFetchPatientProblemRequestsSucceeded => _lastFetchPatientProblemRequestsSucceeded;

  /// Patient: Fetch own Problem Requests ONLY (Authoritative Express API first; never short-circuits on empty anon Supabase response)
  Future<List<dynamic>> fetchPatientProblemRequests({
    String? patientId,
    int? page,
    int? limit,
  }) async {
    _lastFetchPatientProblemRequestsSucceeded = false;
    final currentUserId = SessionService().currentSession?.userId.trim().isNotEmpty == true
        ? SessionService().currentSession!.userId.trim()
        : SupabaseService.safeCurrentUser?.id;
    final targetId = (patientId != null && patientId.trim().isNotEmpty) ? patientId.trim() : currentUserId;

    if (targetId == null || targetId.isEmpty) return [];

    // 1. Primary: Authenticated Express Backend API (works for both Express-only JWT and GoTrue sessions)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode})> loadReqPage(int targetPage) async {
        final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/problem-requests')).replace(queryParameters: {
          'patientId': targetId,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await _httpGet(uri, headers: _headers).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('patient_problem_requests', data['pagination']);
        }
        final list = data is Map ? (data['requests'] ?? const []) : const [];
        return (items: list is List ? List<dynamic>.from(list) : <dynamic>[], meta: meta, statusCode: 200);
      }

      final first = await loadReqPage(page ?? 1);
      if (first.statusCode == 200) {
        _lastFetchPatientProblemRequestsSucceeded = true;
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['_id'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadReqPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      } else if (first.statusCode == 401 || first.statusCode == 403) {
        return [];
      }
    } catch (e) {
      debugPrint('Fetch patient problem requests API notice: $e');
    }

    // 2. Fallback: Direct Supabase ONLY when Express is unreachable AND a valid Supabase GoTrue session exists
    try {
      final client = SupabaseService.safeClient;
      if (client == null || client.auth.currentSession == null) return [];
      final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
      if (uuidRegex.hasMatch(targetId)) {
        final res = await client
            .from('patient_problem_requests')
            .select('''
              *,
              patient:users!patient_id(id, name, email, phone, city, state, pincode),
              dentist:dentists!suggested_dentist_id(
                id,
                speciality,
                users:user_id(name, email, phone),
                clinics:clinic_id(clinic_name, location)
              )
            ''')
            .eq('patient_id', targetId)
            .order('created_at', ascending: false);

        _lastFetchPatientProblemRequestsSucceeded = true;
        return List<dynamic>.from(res);
      }
    } catch (e) {
      debugPrint('Supabase direct fetch patient problem requests notice: $e');
    }

    return [];
  }

  /// Main Admin: Update own editable profile fields (name, phone, location) via authenticated Express API
  Future<Map<String, dynamic>> updateAdminProfile({
    required String name,
    required String phone,
    required String location,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/admin/profile'));
      final response = await _httpPut(
        uri,
        headers: _headers,
        body: jsonEncode({
          'name': name.trim(),
          'phone': phone.trim(),
          'location': location.trim(),
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Unexpected response while updating admin profile.',
      };
    } catch (e) {
      debugPrint('Update Admin Profile API error: $e');
      return {'success': false, 'message': 'Unable to update profile. Please check your connection.'};
    }
  }

  /// Clinic Manager: Update own editable profile fields (name, phone, location, profilePhoto) via authenticated Express API
  Future<Map<String, dynamic>> updateClinicManagerProfile({
    required String name,
    required String phone,
    required String location,
    String? profilePhoto,
    bool removeProfilePhoto = false,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/auth/clinic/profile'));
      final response = await _httpPut(
        uri,
        headers: _headers,
        body: jsonEncode({
          'name': name.trim(),
          'phone': phone.trim(),
          'location': location.trim(),
          if (removeProfilePhoto) 'removeProfilePhoto': true,
          if (removeProfilePhoto) 'profilePhoto': '',
          if (!removeProfilePhoto && profilePhoto != null && profilePhoto.trim().isNotEmpty)
            'profilePhoto': profilePhoto.trim(),
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Unexpected response while updating clinic manager profile.',
      };
    } catch (e) {
      debugPrint('Update Clinic Manager Profile API error: $e');
      return {'success': false, 'message': 'Unable to update profile. Please check your connection.'};
    }
  }

  /// Doctor: Decline an assigned consultation problem request via authenticated Express API
  Future<Map<String, dynamic>> declineProblemRequest(
    String requestId, {
    String? reason,
  }) async {
    final cleanId = requestId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Request ID is required.'};
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/problem-requests/$cleanId/decline'));
      final response = await _httpPatch(
        uri,
        headers: _headers,
        body: jsonEncode({
          if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Failed to decline consultation request.',
      };
    } catch (e) {
      debugPrint('Decline Problem Request API error: $e');
      return {'success': false, 'message': 'Unable to decline consultation request. Please try again.'};
    }
  }

  /// Clinic: Submit a Sponsored Banner / Advertisement Request via trusted Express backend
  Future<Map<String, dynamic>> submitClinicAdRequest({
    required String clinicName,
    required String headline,
    required String targetAudience,
    String? notes,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/ad-requests'));
      final response = await _httpPost(
        uri,
        headers: _headers,
        body: jsonEncode({
          'clinicName': clinicName.trim(),
          'headline': headline.trim(),
          'targetAudience': targetAudience.trim(),
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = jsonDecode(response.body);
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': (response.statusCode == 200 || response.statusCode == 201) && decoded['success'] == true,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Failed to submit sponsored banner request.',
      };
    } catch (e) {
      debugPrint('Submit Clinic Ad Request API error: $e');
      return {'success': false, 'message': 'Unable to submit sponsored banner request. Please try again.'};
    }
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? status})? debugFetchAdminProblemRequestsOverride;

  /// Admin / Sub-Admin: Fetch problem requests (Authoritative Express API first for Sub-Admin district security)
  Future<List<dynamic>> fetchAdminProblemRequests({
    String? status,
    int? page,
    int? limit,
  }) async {
    if (debugFetchAdminProblemRequestsOverride != null) {
      return debugFetchAdminProblemRequestsOverride!(status: status);
    }
    // 1. Primary Express Backend API (enforces Sub-Admin district access control)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode})> loadAdminReqPage(int targetPage) async {
        final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/problem-requests')).replace(queryParameters: {
          if (status != null && status.isNotEmpty) 'status': status,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
            .timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('admin_problem_requests', data['pagination']);
        }
        final list = data is Map ? (data['requests'] ?? const []) : const [];
        return (items: list is List ? List<dynamic>.from(list) : <dynamic>[], meta: meta, statusCode: 200);
      }

      final first = await loadAdminReqPage(page ?? 1);
      if (first.statusCode == 200) {
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['_id'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadAdminReqPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      } else if (first.statusCode == 401 || first.statusCode == 403) {
        return [];
      }
    } catch (e) {
      debugPrint('Fetch admin problem requests API notice: $e');
    }

    // Never expose unfiltered Supabase table rows to Sub-Admin sessions if backend is unreachable
    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole.contains('sub-admin') ||
        sessRole.contains('subadmin') ||
        sessRole.contains('sub_admin') ||
        sessRole.contains('coordinator')) {
      return [];
    }

    final List<dynamic> items = [];
    try {
      var query = Supabase.instance.client.from('patient_problem_requests').select('''
        *,
        patient:users!patient_id(id, name, email, phone, city, state, pincode),
        dentist:dentists!suggested_dentist_id(
          id,
          speciality,
          users:user_id(name, email, phone),
          clinics:clinic_id(clinic_name, location)
        )
      ''');
      if (status != null && status.isNotEmpty) {
        query = query.eq('status', status);
      }
      final res = await query.order('created_at', ascending: false);
      if (res.isNotEmpty) {
        items.addAll(res);
      }
    } catch (e) {
      debugPrint('Supabase direct fetch admin problem requests notice: $e');
    }

    return items;
  }

  bool _lastFetchDentistAssignedRequestsSucceeded = false;
  bool get lastFetchDentistAssignedRequestsSucceeded => _lastFetchDentistAssignedRequestsSucceeded;

  int? _lastFetchDentistAssignedRequestsStatusCode;
  int? get lastFetchDentistAssignedRequestsStatusCode => _lastFetchDentistAssignedRequestsStatusCode;

  String? _lastFetchDentistAssignedRequestsError;
  String? get lastFetchDentistAssignedRequestsError => _lastFetchDentistAssignedRequestsError;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? dentistId, String? dentistName})?
      debugFetchDentistAssignedRequestsOverride;

  /// Dentist: Fetch ONLY active problem requests currently assigned to the logged-in dentist
  Future<List<dynamic>> fetchDentistAssignedRequests({
    String? dentistId,
    String? dentistName,
    int? page,
    int? limit,
  }) async {
    _lastFetchDentistAssignedRequestsSucceeded = false;
    _lastFetchDentistAssignedRequestsStatusCode = null;
    _lastFetchDentistAssignedRequestsError = null;
    if (debugFetchDentistAssignedRequestsOverride != null) {
      final res = await debugFetchDentistAssignedRequestsOverride!(
        dentistId: dentistId,
        dentistName: dentistName,
      );
      _lastFetchDentistAssignedRequestsSucceeded = res['success'] == true;
      if (res['statusCode'] is int) {
        _lastFetchDentistAssignedRequestsStatusCode = res['statusCode'] as int;
      }
      if (res['success'] != true && res['message'] != null) {
        _lastFetchDentistAssignedRequestsError = res['message'].toString();
      }
      return List<dynamic>.from(res['requests'] ?? const []);
    }
    final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    bool isUuid(String? s) => s != null && uuidRegex.hasMatch(s.trim());

    // 1. Primary: Authoritative Edge Function API (enforces active suggested_dentist_id & excludes REASSIGNED/DECLINED)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode, String rawBody})> loadDocReqPage(int targetPage) async {
        final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/dentist/assigned-requests')).replace(queryParameters: {
          if (dentistId != null && dentistId.trim().isNotEmpty) 'dentistId': dentistId.trim(),
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        Future<http.Response> sendGet() => _httpGet(
              uri,
              headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
            ).timeout(const Duration(seconds: 35));

        final sentToken = (currentToken ?? '').trim();
        var response = await sendGet();

        // Retry once after refreshing an expired access token (handles HTTP 401 and auth.js HTTP 403)
        if (_isRetryableTokenAuthFailure(response.statusCode, response.body)) {
          final bodyLower = response.body.toLowerCase();
          final isRevoked = bodyLower.contains('session_revoked') || bodyLower.contains('revoked');
          if (!isRevoked && SessionService().currentSession != null) {
            final latestToken = (SessionService().currentSession?.token ?? currentToken ?? '').trim();
            if (latestToken.isNotEmpty && sentToken.isNotEmpty && latestToken != sentToken) {
              setAuthToken(latestToken);
              response = await sendGet();
            } else {
              final refreshed = await SessionService().refreshAccessTokenIfNeeded(force: true);
              if (refreshed != null &&
                  refreshed.token.trim().isNotEmpty &&
                  SessionService().lastRefreshOutcome == AuthRefreshOutcome.succeeded) {
                setAuthToken(refreshed.token);
                response = await sendGet();
              }
            }
          }
        }

        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode, rawBody: response.body);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('dentist_assigned_requests', data['pagination']);
        }
        final list = data is Map ? (data['requests'] ?? const []) : const [];
        return (items: list is List ? List<dynamic>.from(list) : <dynamic>[], meta: meta, statusCode: 200, rawBody: '');
      }

      final first = await loadDocReqPage(page ?? 1);
      _lastFetchDentistAssignedRequestsStatusCode = first.statusCode;
      if (first.statusCode == 200) {
        _lastFetchDentistAssignedRequestsSucceeded = true;
        _lastFetchDentistAssignedRequestsError = null;
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['_id'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadDocReqPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      } else {
        try {
          final errJson = jsonDecode(first.rawBody);
          if (errJson is Map && errJson['message'] != null) {
            _lastFetchDentistAssignedRequestsError = errJson['message'].toString();
          }
        } catch (_) {}
        if (first.statusCode == 401 || first.statusCode == 403) {
          return [];
        }
      }
    } catch (e) {
      _lastFetchDentistAssignedRequestsError = e.toString();
      debugPrint('Fetch dentist assigned requests Express notice: $e');
    }

    // 2. Fallback: Direct Supabase ONLY when Express is unreachable AND a valid Supabase GoTrue session exists.
    // Strictly query active suggested_dentist_id (NEVER stale dentist_suggestions) so reassigned/declined requests stay hidden.
    try {
      final client = SupabaseService.safeClient;
      if (client == null || client.auth.currentSession == null) return [];
      final currentUserId = (dentistId != null && dentistId.trim().isNotEmpty)
          ? dentistId.trim()
          : client.auth.currentUser?.id;

      if (currentUserId == null || currentUserId.isEmpty) {
        return [];
      }

      String? altDentistTableId;
      String? altUserId;

      if (isUuid(currentUserId)) {
        try {
          final dRes = await client.from('dentists').select('id, user_id').or('id.eq.$currentUserId,user_id.eq.$currentUserId').maybeSingle();
          if (dRes != null) {
            altDentistTableId = dRes['id']?.toString();
            altUserId = dRes['user_id']?.toString();
          }
        } catch (_) {}
      }

      final idsToMatch = <String>{
        if (isUuid(currentUserId)) currentUserId,
        if (altDentistTableId != null && isUuid(altDentistTableId)) altDentistTableId,
        if (altUserId != null && isUuid(altUserId)) altUserId,
      }.toList();

      if (idsToMatch.isEmpty) return [];

      const joinedSelect = '''
        *,
        patient:users!patient_id(id, name, email, phone, city, state, pincode),
        dentist:dentists!suggested_dentist_id(
          id,
          speciality,
          users:user_id(name, email, phone),
          clinics:clinic_id(clinic_name, location)
        )
      ''';

      final orFilter = idsToMatch.map((id) => 'suggested_dentist_id.eq.$id').join(',');
      final res = await client
          .from('patient_problem_requests')
          .select(joinedSelect)
          .or(orFilter)
          .order('created_at', ascending: false);

      final filtered = <dynamic>[];
      for (final item in res) {
        final st = (item['status'] ?? '').toString().trim().toUpperCase();
        if (st == 'PENDING_ADMIN_REVIEW' || st == 'SUBMITTED' || st == 'DECLINED' || st == 'REASSIGNED') {
          continue;
        }
        filtered.add(item);
      }
      _lastFetchDentistAssignedRequestsSucceeded = true;
      return filtered;
    } catch (e) {
      debugPrint('Supabase direct fetch dentist assigned requests notice: $e');
    }

    return [];
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? search, String? state, String? districtId})? debugFetchPatientsOverride;

  /// Admin/Sub-Admin: Fetch registered Patients (Express Backend first for strict Sub-Admin district security)
  Future<List<dynamic>> fetchPatients({
    String? search,
    String? state,
    String? districtId,
    String? registeredFrom,
    String? registeredTo,
    String? status,
    String? assignedDoctorId,
    String? assignmentStatus,
    String? location,
    int? page,
    int? limit,
  }) async {
    if (debugFetchPatientsOverride != null) {
      return debugFetchPatientsOverride!(search: search, state: state, districtId: districtId);
    }

    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, bool authDenied, bool ok})> loadPage(int targetPage) async {
        final qp = <String, String>{
          if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
          if (state != null && state.trim().isNotEmpty && state != 'All') 'state': state.trim(),
          if (districtId != null && districtId.trim().isNotEmpty && districtId != 'All') 'districtId': districtId.trim(),
          if (registeredFrom != null && registeredFrom.trim().isNotEmpty) 'registeredFrom': registeredFrom.trim(),
          if (registeredTo != null && registeredTo.trim().isNotEmpty) 'registeredTo': registeredTo.trim(),
          if (status != null && status.trim().isNotEmpty && status != 'All') 'status': status.trim(),
          if (assignedDoctorId != null && assignedDoctorId.trim().isNotEmpty && assignedDoctorId != 'All') 'assignedDoctorId': assignedDoctorId.trim(),
          if (assignmentStatus != null && assignmentStatus.trim().isNotEmpty && assignmentStatus != 'All') 'assignmentStatus': assignmentStatus.trim(),
          if (location != null && location.trim().isNotEmpty && location != 'All') 'location': location.trim(),
          'page': '$targetPage',
          'limit': '${limit != null && limit > 0 ? limit : 50}',
        };
        final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/patients'))
            .replace(queryParameters: qp);
        final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
            .timeout(const Duration(seconds: 35));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          ApiPaginationMeta? meta;
          if (data is Map && data['pagination'] is Map) {
            meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
            _recordPagination('patients', data['pagination']);
          }
          final list = data is Map ? (data['patients'] ?? const []) : const [];
          return (
            items: list is List ? List<dynamic>.from(list) : <dynamic>[],
            meta: meta,
            authDenied: false,
            ok: true,
          );
        } else if (response.statusCode == 401 || response.statusCode == 403) {
          return (items: <dynamic>[], meta: null, authDenied: true, ok: false);
        }
        return (items: <dynamic>[], meta: null, authDenied: false, ok: false);
      }

      if (page != null && page > 0) {
        final single = await loadPage(page);
        if (single.authDenied) return [];
        if (single.ok) return single.items;
      } else {
        final first = await loadPage(1);
        if (first.authDenied) return [];
        if (first.ok) {
          return await fetchRemainingPaginatedPages<dynamic>(
            firstPageItems: first.items,
            firstPageMeta: first.meta,
            idOf: (p) => p is Map ? (p['id'] ?? p['_id'] ?? '').toString() : '',
            fetchPage: (nextPage) async {
              final r = await loadPage(nextPage);
              return (items: r.items, meta: r.meta);
            },
          );
        }
      }
    } catch (e) {
      debugPrint('Fetch patients API notice: $e');
    }

    // Never bypass backend access control for non-Admin roles (Doctor, Patient, Clinic, Sub-Admin)
    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    final isMainAdminRole = sessRole == 'admin' ||
        sessRole == 'primaryadmin' ||
        sessRole == 'superadmin' ||
        sessRole == 'super_admin';
    if (!isMainAdminRole) {
      return [];
    }

    // Main Admin 24/7 Supabase Cloud Fallback
    try {
      final res = await Supabase.instance.client
          .from('users')
          .select(_safeUsersSelectColumns)
          .ilike('role', 'Patient')
          .order('created_at', ascending: false);
      if (res.isNotEmpty) {
        return res;
      }
    } catch (e) {
      debugPrint('Supabase direct fetch patients notice: $e');
    }

    return [];
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? search})? debugFetchDoctorPatientsOverride;

  /// Doctor: Fetch ONLY patients legitimately associated with the currently logged-in doctor
  Future<List<dynamic>> fetchDoctorPatients({String? search}) async {
    if (debugFetchDoctorPatientsOverride != null) {
      return debugFetchDoctorPatientsOverride!(search: search);
    }

    try {
      final qp = <String, String>{
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/patients'))
          .replace(queryParameters: qp.isNotEmpty ? qp : null);
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data['patients'] ?? [];
        if (list is List) {
          return List<dynamic>.from(list);
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        return [];
      }
    } catch (e) {
      debugPrint('Fetch doctor patients API notice: $e');
    }

    return [];
  }

  /// Doctor: Fetch single associated patient details by ID (enforces backend ownership)
  Future<Map<String, dynamic>> fetchDoctorPatientById(String patientId) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/patients/${patientId.trim()}'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Access Denied.',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to verify patient access.',
      };
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String query})?
      debugSearchDoctorSpecialistsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()?
      debugFetchDoctorFavouriteDoctorsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String targetDoctorId})?
      debugAddDoctorFavouriteDoctorOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String targetDoctorId})?
      debugRemoveDoctorFavouriteDoctorOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()?
      debugFetchDoctorFavouriteClinicsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String clinicId})?
      debugAddDoctorFavouriteClinicOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String clinicId})?
      debugRemoveDoctorFavouriteClinicOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()?
      debugFetchClinicFavouriteDoctorsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String targetDoctorId})?
      debugAddClinicFavouriteDoctorOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String targetDoctorId})?
      debugRemoveClinicFavouriteDoctorOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()?
      debugFetchClinicFavouriteClinicsOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String clinicId})?
      debugAddClinicFavouriteClinicOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({required String clinicId})?
      debugRemoveClinicFavouriteClinicOverride;

  /// Doctor: Search specialist doctors (strictly search-based; returns empty list when query is empty)
  Future<Map<String, dynamic>> searchDoctorSpecialists({required String query}) async {
    final cleanQ = query.trim();
    if (cleanQ.isEmpty) {
      return {'success': true, 'query': '', 'count': 0, 'doctors': const <dynamic>[]};
    }
    if (debugSearchDoctorSpecialistsOverride != null) {
      return debugSearchDoctorSpecialistsOverride!(query: cleanQ);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/specialists/search'))
          .replace(queryParameters: {'q': cleanQ});
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'doctors': const <dynamic>[],
        'message': (data is Map ? data['message'] : null) ?? 'Could not search specialists.',
      };
    } catch (e) {
      debugPrint('Doctor specialist search API notice: $e');
      return {
        'success': false,
        'doctors': const <dynamic>[],
        'message': 'Unable to reach specialist directory. Please try again.',
      };
    }
  }

  /// Doctor: Fetch authenticated doctor's own Favourite Specialist Doctors
  Future<Map<String, dynamic>> fetchDoctorFavouriteDoctors() async {
    if (debugFetchDoctorFavouriteDoctorsOverride != null) {
      return debugFetchDoctorFavouriteDoctorsOverride!();
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-doctors'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      _handlePossibleSessionRevocation(response.statusCode, data);
      return {
        'success': false,
        'statusCode': response.statusCode,
        'doctorIds': const <String>[],
        'doctors': const <dynamic>[],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to load favourite doctors.',
      };
    } catch (e) {
      debugPrint('Fetch doctor favourite doctors notice: $e');
      return {
        'success': false,
        'doctorIds': const <String>[],
        'doctors': const <dynamic>[],
        'message': 'Unable to load favourite doctors.',
      };
    }
  }

  /// Doctor: Add a specialist to the authenticated doctor's Favourite Doctors list
  Future<Map<String, dynamic>> addDoctorFavouriteDoctor({required String targetDoctorId}) async {
    final cleanId = targetDoctorId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Specialist doctor ID is required.'};
    }
    if (debugAddDoctorFavouriteDoctorOverride != null) {
      return debugAddDoctorFavouriteDoctorOverride!(targetDoctorId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-doctors'));
      final response = await http
          .post(
            uri,
            headers: _headersWithUser(),
            body: jsonEncode({'doctorId': cleanId, 'targetDoctorId': cleanId}),
          )
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not add favourite doctor.',
      };
    } catch (e) {
      debugPrint('Add doctor favourite doctor notice: $e');
      return {'success': false, 'message': 'Unable to save favourite doctor.'};
    }
  }

  /// Doctor: Remove a specialist from the authenticated doctor's Favourite Doctors list
  Future<Map<String, dynamic>> removeDoctorFavouriteDoctor({required String targetDoctorId}) async {
    final cleanId = targetDoctorId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Specialist doctor ID is required.'};
    }
    if (debugRemoveDoctorFavouriteDoctorOverride != null) {
      return debugRemoveDoctorFavouriteDoctorOverride!(targetDoctorId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-doctors/${Uri.encodeComponent(cleanId)}'));
      final response = await http.delete(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not remove favourite doctor.',
      };
    } catch (e) {
      debugPrint('Remove doctor favourite doctor notice: $e');
      return {'success': false, 'message': 'Unable to remove favourite doctor.'};
    }
  }

  /// Doctor: Fetch authenticated doctor's own Favourite Clinics
  Future<Map<String, dynamic>> fetchDoctorFavouriteClinics() async {
    if (debugFetchDoctorFavouriteClinicsOverride != null) {
      return debugFetchDoctorFavouriteClinicsOverride!();
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-clinics'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      _handlePossibleSessionRevocation(response.statusCode, data);
      return {
        'success': false,
        'statusCode': response.statusCode,
        'clinicIds': const <String>[],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to load favourite clinics.',
      };
    } catch (e) {
      debugPrint('Fetch doctor favourite clinics notice: $e');
      return {
        'success': false,
        'clinicIds': const <String>[],
        'message': 'Unable to load favourite clinics.',
      };
    }
  }

  /// Doctor: Add a clinic to the authenticated doctor's Favourite Clinics list
  Future<Map<String, dynamic>> addDoctorFavouriteClinic({required String clinicId}) async {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Clinic ID is required.'};
    }
    if (debugAddDoctorFavouriteClinicOverride != null) {
      return debugAddDoctorFavouriteClinicOverride!(clinicId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-clinics'));
      final response = await http
          .post(
            uri,
            headers: _headersWithUser(),
            body: jsonEncode({'clinicId': cleanId}),
          )
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not add favourite clinic.',
      };
    } catch (e) {
      debugPrint('Add doctor favourite clinic notice: $e');
      return {'success': false, 'message': 'Unable to save favourite clinic.'};
    }
  }

  /// Doctor: Remove a clinic from the authenticated doctor's Favourite Clinics list
  Future<Map<String, dynamic>> removeDoctorFavouriteClinic({required String clinicId}) async {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Clinic ID is required.'};
    }
    if (debugRemoveDoctorFavouriteClinicOverride != null) {
      return debugRemoveDoctorFavouriteClinicOverride!(clinicId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor/favourite-clinics/${Uri.encodeComponent(cleanId)}'));
      final response = await http.delete(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not remove favourite clinic.',
      };
    } catch (e) {
      debugPrint('Remove doctor favourite clinic notice: $e');
      return {'success': false, 'message': 'Unable to remove favourite clinic.'};
    }
  }

  /// Clinic: Fetch authenticated clinic's own Favourite Doctors
  Future<Map<String, dynamic>> fetchClinicFavouriteDoctors() async {
    if (debugFetchClinicFavouriteDoctorsOverride != null) {
      return debugFetchClinicFavouriteDoctorsOverride!();
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-doctors'));
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      _handlePossibleSessionRevocation(response.statusCode, data);
      return {
        'success': false,
        'statusCode': response.statusCode,
        'doctorIds': const <String>[],
        'doctors': const <dynamic>[],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to load favourite doctors.',
      };
    } catch (e) {
      debugPrint('Fetch clinic favourite doctors notice: $e');
      return {
        'success': false,
        'doctorIds': const <String>[],
        'doctors': const <dynamic>[],
        'message': 'Unable to load favourite doctors.',
      };
    }
  }

  /// Clinic: Add a doctor to the authenticated clinic's Favourite Doctors list
  Future<Map<String, dynamic>> addClinicFavouriteDoctor({required String targetDoctorId}) async {
    final cleanId = targetDoctorId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Doctor ID is required.'};
    }
    if (debugAddClinicFavouriteDoctorOverride != null) {
      return debugAddClinicFavouriteDoctorOverride!(targetDoctorId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-doctors'));
      final response = await _httpPost(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode({'targetDoctorId': cleanId, 'doctorId': cleanId}),
      ).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not add favourite doctor.',
      };
    } catch (e) {
      debugPrint('Add clinic favourite doctor notice: $e');
      return {'success': false, 'message': 'Unable to save favourite doctor.'};
    }
  }

  /// Clinic: Remove a doctor from the authenticated clinic's Favourite Doctors list
  Future<Map<String, dynamic>> removeClinicFavouriteDoctor({required String targetDoctorId}) async {
    final cleanId = targetDoctorId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Doctor ID is required.'};
    }
    if (debugRemoveClinicFavouriteDoctorOverride != null) {
      return debugRemoveClinicFavouriteDoctorOverride!(targetDoctorId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-doctors/${Uri.encodeComponent(cleanId)}'));
      final response = await _httpDelete(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not remove favourite doctor.',
      };
    } catch (e) {
      debugPrint('Remove clinic favourite doctor notice: $e');
      return {'success': false, 'message': 'Unable to remove favourite doctor.'};
    }
  }

  /// Clinic: Fetch authenticated clinic's own Favourite Clinics
  Future<Map<String, dynamic>> fetchClinicFavouriteClinics() async {
    if (debugFetchClinicFavouriteClinicsOverride != null) {
      return debugFetchClinicFavouriteClinicsOverride!();
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-clinics'));
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      _handlePossibleSessionRevocation(response.statusCode, data);
      return {
        'success': false,
        'statusCode': response.statusCode,
        'clinicIds': const <String>[],
        'message': (data is Map ? data['message'] : null) ?? 'Unable to load favourite clinics.',
      };
    } catch (e) {
      debugPrint('Fetch clinic favourite clinics notice: $e');
      return {
        'success': false,
        'clinicIds': const <String>[],
        'message': 'Unable to load favourite clinics.',
      };
    }
  }

  /// Clinic: Add another clinic to the authenticated clinic's Favourite Clinics list
  Future<Map<String, dynamic>> addClinicFavouriteClinic({required String clinicId}) async {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Clinic ID is required.'};
    }
    if (debugAddClinicFavouriteClinicOverride != null) {
      return debugAddClinicFavouriteClinicOverride!(clinicId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-clinics'));
      final response = await _httpPost(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode({'clinicId': cleanId}),
      ).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not add favourite clinic.',
      };
    } catch (e) {
      debugPrint('Add clinic favourite clinic notice: $e');
      return {'success': false, 'message': 'Unable to save favourite clinic.'};
    }
  }

  /// Clinic: Remove a clinic from the authenticated clinic's Favourite Clinics list
  Future<Map<String, dynamic>> removeClinicFavouriteClinic({required String clinicId}) async {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Clinic ID is required.'};
    }
    if (debugRemoveClinicFavouriteClinicOverride != null) {
      return debugRemoveClinicFavouriteClinicOverride!(clinicId: cleanId);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/favourite-clinics/${Uri.encodeComponent(cleanId)}'));
      final response = await _httpDelete(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic> && data['success'] == true) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Could not remove favourite clinic.',
      };
    } catch (e) {
      debugPrint('Remove clinic favourite clinic notice: $e');
      return {'success': false, 'message': 'Unable to remove favourite clinic.'};
    }
  }

  /// Fetch a single patient profile by ID (enforces Sub-Admin district access on backend)
  Future<Map<String, dynamic>> fetchPatientById(String patientId) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/patients/${patientId.trim()}'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && data is Map<String, dynamic>) {
        return data;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message'] : null) ?? 'Access Denied.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Unable to fetch patient details: $e'};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String name,
    required String phone,
    String? email,
    String? password,
    String? city,
    String? pincode,
    List<String>? languages,
    List<String>? permissions,
    List<String>? districtIds,
    String status,
    String? profilePhoto,
  })? debugCreateSubAdminOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String id,
    String? name,
    String? phone,
    String? email,
    String? city,
    String? pincode,
    List<String>? languages,
    String? password,
    String? status,
    List<String>? permissions,
    List<String>? districtIds,
    String? profilePhoto,
  })? debugUpdateSubAdminOverride;

  String _canonicalPhone10(String raw) {
    final digits = raw.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 14 && digits.startsWith('0091')) return digits.substring(4);
    if (digits.length == 13 && digits.startsWith('910')) return digits.substring(3);
    if (digits.length == 12 && digits.startsWith('91')) return digits.substring(2);
    if (digits.length == 11 && digits.startsWith('0')) return digits.substring(1);
    return digits;
  }

  /// Create Sub-Admin (Primary Admin only)
  Future<Map<String, dynamic>> createSubAdmin({
    required String name,
    required String phone,
    String? email,
    String? password,
    String? city,
    String? pincode,
    List<String>? languages,
    List<String>? permissions,
    List<String>? districtIds,
    String status = 'ACTIVE',
    String? profilePhoto,
  }) async {
    if (debugCreateSubAdminOverride != null) {
      return debugCreateSubAdminOverride!(
        name: name,
        phone: phone,
        email: email,
        password: password,
        city: city,
        pincode: pincode,
        languages: languages,
        permissions: permissions,
        districtIds: districtIds,
        status: status,
        profilePhoto: profilePhoto,
      );
    }

    final cleanName = name.trim();
    final cleanPhone10 = _canonicalPhone10(phone);
    final cleanEmail = (email != null && email.trim().isNotEmpty) ? email.trim().toLowerCase() : '';
    final customPassword = (password != null && password.trim().isNotEmpty) ? password.trim() : null;
    final userLanguages = (languages != null && languages.isNotEmpty) ? languages : ['English'];

    if (cleanName.isEmpty) {
      return {
        'success': false,
        'code': 'MISSING_NAME',
        'message': 'Full name is required for Coordinator creation.',
      };
    }
    if (cleanPhone10.length != 10 || !RegExp(r'^\d{10}$').hasMatch(cleanPhone10)) {
      return {
        'success': false,
        'code': 'INVALID_PHONE',
        'message': 'Please enter a valid 10-digit mobile phone number.',
      };
    }
    if (cleanEmail.isNotEmpty && !cleanEmail.endsWith('@dentaguru.internal')) {
      if (!RegExp(r'^\S+@\S+\.\S+$').hasMatch(cleanEmail)) {
        return {
          'success': false,
          'code': 'INVALID_EMAIL',
          'message': 'Please enter a valid email address.',
        };
      }
    }
    if (customPassword != null && customPassword.length < 6) {
      return {
        'success': false,
        'code': 'INVALID_PASSWORD',
        'message': 'Password must be at least 6 characters long.',
      };
    }

    const forbiddenPerms = {'*', 'ALL', 'ADMIN_SUBADMIN_MANAGE', 'ADMIN_DISTRICT_MANAGE', 'ADMIN_SYSTEM_CONFIG'};
    final rawPerms = (permissions != null && permissions.isNotEmpty)
        ? permissions
            .map((p) => p.trim().toUpperCase())
            .where((p) => p.isNotEmpty && !forbiddenPerms.contains(p))
            .toList()
        : <String>['PATIENT_VIEW'];
    final perms = rawPerms.isNotEmpty ? rawPerms : <String>['PATIENT_VIEW'];

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins'));
      final body = jsonEncode({
        'name': cleanName,
        'phone': cleanPhone10,
        if (cleanEmail.isNotEmpty) 'email': cleanEmail,
        if (customPassword != null) 'password': customPassword,
        'status': status.trim().toUpperCase(),
        'permissions': perms,
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
        'languages': userLanguages,
        if (districtIds != null && districtIds.isNotEmpty) 'districtIds': districtIds,
        if (profilePhoto != null && profilePhoto.trim().isNotEmpty) 'profilePhoto': profilePhoto.trim(),
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.post(url, headers: _headersWithUser(), body: body)
              : http.post(url, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));

      Map<String, dynamic> data = <String, dynamic>{};
      if (response.body.isNotEmpty) {
        try {
          final decoded = jsonDecode(response.body);
          if (decoded is Map) {
            data = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {
          'success': true,
          'message': data['message'] ?? 'Coordinator created successfully.',
          'subAdmin': data['subAdmin'],
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Failed to create Coordinator.',
      };
    } catch (e) {
      debugPrint('Create Sub-Admin backend notice: $e');
    }

    // Direct Supabase users.insert / sub_admin_permissions / sub_admin_districts fallback removed:
    // Express POST /admin/sub-admins enforces Main Admin RBAC, bcrypt password hashing, and audit trail.
    return {'success': false, 'message': 'Failed to create Coordinator'};
  }

  @visibleForTesting
  static Future<List<dynamic>> Function()? debugFetchSubAdminsOverride;

  bool _lastFetchSubAdminsSucceeded = false;
  bool get lastFetchSubAdminsSucceeded => _lastFetchSubAdminsSucceeded;

  String? _lastSubAdminToggleError;
  String? get lastSubAdminToggleError => _lastSubAdminToggleError;

  String? _lastSubAdminConfirmedStatus;
  String? get lastSubAdminConfirmedStatus => _lastSubAdminConfirmedStatus;

  /// Fetch all Sub-Admins
  Future<List<dynamic>> fetchSubAdmins() async {
    _lastFetchSubAdminsSucceeded = false;
    if (debugFetchSubAdminsOverride != null) {
      _lastFetchSubAdminsSucceeded = true;
      return debugFetchSubAdminsOverride!();
    }
    // 1. Try Backend API query first (Returns rich assignedDistricts, assignedPatientsCount, last_activity)
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final list = data['subAdmins'] ?? [];
        if (list is List) {
          _lastFetchSubAdminsSucceeded = true;
          return list;
        }
      }
    } catch (e) {
      debugPrint('Fetch sub-admins backend API notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback Query
    try {
      final res = await Supabase.instance.client
          .from('users')
          .select(_safeUsersSelectColumns)
          .or('role.ilike.%sub-admin%,role.ilike.%subadmin%')
          .order('created_at', ascending: false);
      _lastFetchSubAdminsSucceeded = true;
      if (res.isNotEmpty) {
        final subAdminList = <Map<String, dynamic>>[];
        for (final row in res) {
          final map = Map<String, dynamic>.from(row);
          final colStatus = (map['status'] ?? '').toString().trim().toUpperCase();
          String? metaStatus;
          if (map['device_token'] != null && map['device_token'].toString().startsWith('{')) {
            try {
              final meta = jsonDecode(map['device_token'].toString());
              if (meta['permissions'] != null) map['permissions'] = meta['permissions'];
              if (meta['status'] != null) metaStatus = meta['status'].toString().trim().toUpperCase();
              if (meta['districtIds'] != null) map['assignedDistrictIds'] = meta['districtIds'];
              if (meta['city'] != null && (map['city'] == null || map['city'].toString().isEmpty)) {
                map['city'] = meta['city'];
              }
              if (meta['pincode'] != null && (map['pincode'] == null || map['pincode'].toString().isEmpty)) {
                map['pincode'] = meta['pincode'];
              }
              if (meta['languages'] != null && map['languages'] == null) {
                map['languages'] = meta['languages'];
              }
              if (meta['profilePhoto'] != null && map['profilePhoto'] == null) {
                map['profilePhoto'] = meta['profilePhoto'];
              }
            } catch (_) {}
          }
          if (map['profilePhoto'] == null && map['biometric_token'] != null) {
            map['profilePhoto'] = map['biometric_token'];
          }
          map['status'] = colStatus.isNotEmpty ? colStatus : (metaStatus != null && metaStatus.isNotEmpty ? metaStatus : 'ACTIVE');
          // Direct client reads on sub_admin_permissions and sub_admin_districts are revoked under Migration 09;
          // Express GET /admin/sub-admins is authoritative for full permissions and assigned districts.
          map['permissions'] ??= ['PATIENT_VIEW'];
          map['assignedDistricts'] ??= [];

          subAdminList.add(map);
        }
        return subAdminList;
      }
    } catch (e) {
      debugPrint('Fetch sub-admins Supabase direct notice: $e');
    }

    return [];
  }

  /// Update Sub-Admin details & permissions
  Future<Map<String, dynamic>> updateSubAdmin({
    required String id,
    String? name,
    String? phone,
    String? email,
    String? city,
    String? pincode,
    List<String>? languages,
    String? password,
    String? status,
    List<String>? permissions,
    List<String>? districtIds,
    String? profilePhoto,
  }) async {
    if (debugUpdateSubAdminOverride != null) {
      return debugUpdateSubAdminOverride!(
        id: id,
        name: name,
        phone: phone,
        email: email,
        city: city,
        pincode: pincode,
        languages: languages,
        password: password,
        status: status,
        permissions: permissions,
        districtIds: districtIds,
        profilePhoto: profilePhoto,
      );
    }

    final normalizedStatus = status?.trim().toUpperCase();
    final cleanPhone10 = phone != null ? _canonicalPhone10(phone) : null;
    if (cleanPhone10 != null && (cleanPhone10.length != 10 || !RegExp(r'^\d{10}$').hasMatch(cleanPhone10))) {
      return {
        'success': false,
        'code': 'INVALID_PHONE',
        'message': 'Please enter a valid 10-digit mobile number.',
      };
    }
    final cleanEmail = (email != null && email.trim().isNotEmpty) ? email.trim().toLowerCase() : null;
    if (cleanEmail != null && !cleanEmail.endsWith('@dentaguru.internal') && !RegExp(r'^\S+@\S+\.\S+$').hasMatch(cleanEmail)) {
      return {
        'success': false,
        'code': 'INVALID_EMAIL',
        'message': 'Please enter a valid email address.',
      };
    }

    // 1. Authoritative Express Backend Update first (persists users.status, permissions table, districts, audit log)
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$id'));
      final payload = <String, dynamic>{};
      if (name != null) payload['name'] = name.trim();
      if (cleanPhone10 != null) payload['phone'] = cleanPhone10;
      if (cleanEmail != null) payload['email'] = cleanEmail;
      if (city != null) payload['city'] = city.trim();
      if (pincode != null) payload['pincode'] = pincode.trim();
      if (languages != null && languages.isNotEmpty) payload['languages'] = languages;
      if (profilePhoto != null && profilePhoto.trim().isNotEmpty) payload['profilePhoto'] = profilePhoto.trim();
      if (password != null && password.trim().isNotEmpty) payload['password'] = password.trim();
      if (normalizedStatus != null && normalizedStatus.isNotEmpty) payload['status'] = normalizedStatus;
      if (permissions != null) payload['permissions'] = permissions;
      if (districtIds != null) payload['districtIds'] = districtIds;

      final client = debugHttpClient;
      final body = jsonEncode(payload);
      final response = await (client != null
              ? client.put(url, headers: _headersWithUser(), body: body)
              : http.put(url, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          return {
            'success': true,
            'message': data['message'] ?? 'Coordinator updated successfully.',
            'subAdmin': data['subAdmin'],
          };
        }
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        final data = jsonDecode(response.body);
        return {
          'success': false,
          if (data['code'] != null) 'code': data['code'],
          'message': data['message'] ?? 'Failed to update Coordinator.',
        };
      }
    } catch (e) {
      debugPrint('Update Sub-Admin backend API notice ($e).');
    }

    // Direct Supabase users.device_token / sub_admin_districts fallback removed:
    // Express PUT /admin/sub-admins/:id enforces Main Admin RBAC, password hashing, and audit trail.
    return {'success': false, 'message': 'Failed to update Coordinator.'};
  }

  /// Toggle Sub-Admin Status (Activate / Deactivate) — Authoritative Backend Persistence with 24/7 Supabase Fallback
  Future<bool> toggleSubAdminStatus(String id, {String? status, bool? isActive}) async {
    _lastSubAdminToggleError = null;
    _lastSubAdminConfirmedStatus = null;
    if (debugToggleSubAdminStatusOverride != null) {
      final ok = await debugToggleSubAdminStatusOverride!(id, status: status, isActive: isActive);
      if (ok) {
        _lastSubAdminConfirmedStatus = (status ?? (isActive == true ? 'ACTIVE' : 'INACTIVE')).trim().toUpperCase();
      } else {
        _lastSubAdminToggleError = 'Status update rejected.';
      }
      return ok;
    }

    final targetStatus = (status ?? (isActive == true ? 'ACTIVE' : 'INACTIVE')).trim().toUpperCase();

    // 1. Express Backend API first (persists status column + status_updated_at/by, revokes sessions, logs audit)
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$id/status'));
      final body = jsonEncode({
        'status': targetStatus,
        'is_active': targetStatus == 'ACTIVE',
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.patch(url, headers: _headersWithUser(), body: body)
              : http.patch(url, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));

      final Map<String, dynamic> data = response.body.isNotEmpty
          ? (jsonDecode(response.body) as Map<String, dynamic>? ?? {})
          : {};

      if (response.statusCode == 200 && data['success'] == true) {
        final returnedStatus = (data['subAdmin']?['status'] ?? targetStatus).toString().trim().toUpperCase();
        _lastSubAdminConfirmedStatus = returnedStatus;
        return returnedStatus == targetStatus;
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        _lastSubAdminToggleError = (data['message'] ?? 'Unauthorized or invalid status update request.').toString();
        return false;
      }
      _lastSubAdminToggleError = (data['message'] ?? 'Backend returned status ${response.statusCode}').toString();
    } catch (e) {
      debugPrint('Toggle sub-admin status backend notice ($e).');
      _lastSubAdminToggleError = 'Unable to update status. Please check network connection.';
    }

    // Direct Supabase users.device_token / refresh_tokens fallback removed:
    // Express PATCH /admin/sub-admins/:id/status enforces RBAC, session revocation, and audit trail.
    return false;
  }

  /// Delete Sub-Admin (Authoritative Express backend only; direct client deletes are revoked under Migration 09)
  Future<bool> deleteSubAdmin(String id) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$id'));
      final response = await _httpDelete(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Delete Sub-Admin API notice: $e');
      return false;
    }
  }

  // ==========================================
  // DISTRICT MANAGEMENT APIS
  // ==========================================

  /// Fetch all active districts (Public / Dropdown use)
  Future<List<dynamic>> fetchDistricts() async {
    // 1. Express backend API call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/districts'));
      final response = await http.get(url, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['districts'] is List) {
          return data['districts'];
        }
      }
    } catch (e) {
      debugPrint('Fetch districts API notice: $e');
    }

    // 2. Supabase Cloud Fallback
    try {
      final res = await Supabase.instance.client
          .from('districts')
          .select()
          .eq('is_active', true)
          .order('name', ascending: true);
      if (res.isNotEmpty) return res;
    } catch (e) {
      debugPrint('Fetch districts Supabase notice: $e');
    }

    return [];
  }

  /// Fetch all districts for Admin with filters (includes inactive)
  Future<List<dynamic>> fetchAdminDistricts({String? search, bool? isActive}) async {
    // 1. Express backend API
    try {
      final queryParams = <String, String>{};
      if (search != null && search.trim().isNotEmpty) queryParams['search'] = search.trim();
      if (isActive != null) queryParams['status'] = isActive ? 'active' : 'inactive';

      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/districts')).replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['districts'] is List) {
          return data['districts'];
        }
      }
    } catch (e) {
      debugPrint('Fetch admin districts API notice: $e');
    }

    // 2. Supabase Cloud Fallback
    try {
      var query = Supabase.instance.client.from('districts').select();
      if (isActive != null) {
        query = query.eq('is_active', isActive);
      }
      final res = await query.order('name', ascending: true);
      if (res.isNotEmpty) return res;
    } catch (e) {
      debugPrint('Fetch admin districts Supabase notice: $e');
    }

    return [];
  }

  /// Create a new District
  Future<Map<String, dynamic>> createDistrict({
    required String name,
    required String state,
    String? code,
    bool isActive = true,
  }) async {
    // 1. Express API call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/districts'));
      final response = await http.post(
        url,
        headers: _headers,
        body: jsonEncode({
          'name': name.trim(),
          'state': state.trim(),
          if (code != null && code.trim().isNotEmpty) 'code': code.trim().toUpperCase(),
          'is_active': isActive,
        }),
      ).timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true, 'district': data['district'], 'message': data['message'] ?? 'District created.'};
      }
      return {
        'success': false,
        'message': (data['message'] ?? 'Failed to create district (HTTP ${response.statusCode})').toString(),
      };
    } catch (e) {
      debugPrint('Create district API error: $e');
      return {'success': false, 'message': 'Failed to create district. Please check your connection.'};
    }
  }

  /// Update District (Express-authoritative)
  Future<Map<String, dynamic>> updateDistrict({
    required String id,
    required String name,
    required String state,
    String? code,
    bool? isActive,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/districts/$id'));
      final payload = <String, dynamic>{
        'name': name.trim(),
        'state': state.trim(),
        if (code != null && code.trim().isNotEmpty) 'code': code.trim().toUpperCase(),
        if (isActive != null) 'is_active': isActive,
      };
      final response = await http.put(url, headers: _headers, body: jsonEncode(payload)).timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if (response.statusCode == 200) {
        return {'success': true, 'district': data['district'], 'message': data['message'] ?? 'District updated.'};
      }
      return {
        'success': false,
        'message': (data['message'] ?? 'Failed to update district (HTTP ${response.statusCode})').toString(),
      };
    } catch (e) {
      debugPrint('Update district API error: $e');
      return {'success': false, 'message': 'Failed to update district. Please check your connection.'};
    }
  }

  /// Toggle District active/inactive status (Express-authoritative; never fakes success)
  Future<bool> toggleDistrictStatus(String id, bool isActive) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/districts/$id/status'));
      final response = await http
          .patch(url, headers: _headers, body: jsonEncode({'is_active': isActive}))
          .timeout(const Duration(seconds: 35));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('Toggle district status API error: $e');
      return false;
    }
  }

  /// Fetch assigned districts for a Sub-Admin (Express-only; sub_admin_districts has zero client grants under Migration 09)
  Future<List<dynamic>> fetchSubAdminDistricts(String subAdminId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/districts'));
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['districts'] is List) {
          return data['districts'];
        }
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        return [];
      }
    } catch (e) {
      debugPrint('Fetch Sub-Admin districts API notice: $e');
    }
    return [];
  }

  /// Fetch public active districts catalog (accessible by Coordinators & Admins so real DB UUIDs are always hydrated).
  Future<List<dynamic>> fetchPublicDistricts() async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/districts'));
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['districts'] is List) {
          return data['districts'];
        }
      }
    } catch (e) {
      debugPrint('Fetch public districts API notice: $e');
    }
    return [];
  }

  static Future<Map<String, dynamic>> Function()? debugCoordinatorDashboardOverride;

  /// Fetch backend-enforced district-scoped Coordinator Dashboard summary metrics.
  Future<Map<String, dynamic>> fetchCoordinatorDashboard({String? districtId}) async {
    if (debugCoordinatorDashboardOverride != null) {
      return debugCoordinatorDashboardOverride!();
    }
    try {
      final queryParams = <String, String>{};
      if (districtId != null && districtId.trim().isNotEmpty) {
        queryParams['districtId'] = districtId.trim();
      }
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/coordinator/dashboard'))
          .replace(queryParameters: queryParams.isNotEmpty ? queryParams : null);
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['success'] == true) {
          return Map<String, dynamic>.from(data);
        }
      }
    } catch (e) {
      debugPrint('Fetch coordinator dashboard API notice: $e');
    }
    return const {};
  }

  /// Assign multiple districts to a Sub-Admin (Main Admin only via Express; direct client writes are revoked under Migration 09)
  Future<Map<String, dynamic>> assignSubAdminDistricts(String subAdminId, List<String> districtIds) async {
    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole.contains('sub-admin') || sessRole.contains('subadmin') || sessRole.contains('sub_admin')) {
      return {'success': false, 'message': 'Coordinators cannot modify district assignments.'};
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/districts'));
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({'districtIds': districtIds}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return {
          'success': true,
          'assignedDistricts': data['districts'] ?? data['assignedDistricts'] ?? [],
        };
      }
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (data is Map ? data['message']?.toString() : null) ?? 'Failed to assign districts.',
      };
    } catch (e) {
      debugPrint('Assign Sub-Admin districts API notice: $e');
      return {'success': false, 'message': 'Unable to assign districts right now. Server unreachable.'};
    }
  }

  /// Remove single district assignment from Sub-Admin (Main Admin only via Express)
  Future<bool> removeSubAdminDistrict(String subAdminId, String districtId) async {
    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole.contains('sub-admin') || sessRole.contains('subadmin') || sessRole.contains('sub_admin')) {
      return false;
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/districts/$districtId'));
      final res = await _httpDelete(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (res.statusCode == 200) return true;
      return false;
    } catch (e) {
      debugPrint('Remove subadmin district API notice: $e');
      return false;
    }
  }

  // ==========================================
  // SUB-ADMIN PERMISSIONS & AUDIT APIS
  // ==========================================

  /// Fetch Sub-Admin Permissions & Audit History
  Future<Map<String, dynamic>> fetchSubAdminPermissions(String subAdminId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/permissions'));
      final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
    } catch (e) {
      debugPrint('Fetch Sub-Admin permissions API notice: $e');
    }

    return {'success': false, 'permissions': [], 'history': []};
  }

  /// Update Sub-Admin Permissions (Main Admin only - strictly audited)
  Future<Map<String, dynamic>> updateSubAdminPermissions(String subAdminId, List<String> permissions) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/permissions'));
      final body = jsonEncode({'permissions': permissions});
      final client = debugHttpClient;
      final response = await (client != null
              ? client.put(url, headers: _headersWithUser(), body: body)
              : http.put(url, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
      if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404) {
        final data = jsonDecode(response.body);
        return {'success': false, 'message': data['message'] ?? 'Failed to update permissions.'};
      }
    } catch (e) {
      debugPrint('Update Sub-Admin permissions API notice: $e');
    }

    // Direct Supabase users.device_token fallback removed:
    // Express PUT /admin/sub-admins/:id/permissions enforces Main Admin RBAC and permission_change_history audit.
    return {'success': false, 'message': 'Failed to update permissions'};
  }

  /// Fetch patient assignment history by a specific Sub-Admin (Express-only; zero client grants under Migration 09)
  Future<List<dynamic>> fetchSubAdminAssignmentHistory(String subAdminId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/sub-admins/$subAdminId/assignment-history'));
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true) {
          if (data['assignments'] is List) return data['assignments'];
          if (data['history'] is List) return data['history'];
        }
      }
    } catch (e) {
      debugPrint('Fetch Sub-Admin assignment history API notice: $e');
    }
    return [];
  }

  // ==========================================
  // PATIENT ASSIGNMENTS & IMMUTABLE AUDIT TRAIL
  // ==========================================

  /// Assign a Patient to a Doctor (Main Admin or Sub-Admin via Express; zero client grants under Migration 09)
  Future<Map<String, dynamic>> assignPatientToDoctor({
    required String patientId,
    required String dentistId,
    String? clinicId,
    String? districtId,
    String? reason,
    String? notes,
    String? scheduledDate,
    String? timeSlot,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient-assignments'));
      final response = await _httpPost(
        url,
        headers: _headers,
        body: jsonEncode({
          'patientId': patientId,
          'dentistId': dentistId,
          if (clinicId != null) 'clinicId': clinicId,
          if (districtId != null) 'districtId': districtId,
          if (reason != null) 'reason': reason,
          if (notes != null) 'notes': notes,
          if (scheduledDate != null) 'scheduledDate': scheduledDate,
          if (timeSlot != null) 'timeSlot': timeSlot,
        }),
      ).timeout(const Duration(seconds: 35));
      final data = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 || response.statusCode == 201) {
        return {
          'success': true,
          'assignment': data['assignment'],
          'message': data['message'] ?? 'Patient assigned successfully.',
        };
      } else {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': (data is Map ? data['message']?.toString() : null) ?? 'Failed to assign patient.',
        };
      }
    } catch (e) {
      debugPrint('Assign patient API notice: $e');
      return {'success': false, 'message': 'Unable to assign patient right now. Server unreachable.'};
    }
  }

  /// Reassign a Patient problem request to a different Doctor (Main Admin or Sub-Admin)
  Future<Map<String, dynamic>> reassignPatient({
    required String patientId,
    required String newDentistId,
    String? requestId,
    String? previousAssignmentId,
    String? reason,
    String? notes,
    bool confirmUnavailable = false,
    String? expectedUpdatedAt,
  }) async {
    // 1. Express backend API call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient-assignments/reassign'));
      final payload = jsonEncode({
        'patientId': patientId,
        'newDoctorId': newDentistId,
        'newDentistId': newDentistId,
        if (requestId != null && requestId.trim().isNotEmpty) 'requestId': requestId.trim(),
        if (previousAssignmentId != null && previousAssignmentId.trim().isNotEmpty)
          'previousAssignmentId': previousAssignmentId.trim(),
        'reason': reason ?? 'Doctor reassignment requested',
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        if (confirmUnavailable) 'confirmUnavailable': true,
        if (expectedUpdatedAt != null && expectedUpdatedAt.trim().isNotEmpty)
          'expectedUpdatedAt': expectedUpdatedAt.trim(),
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.post(url, headers: _headersWithUser(), body: payload)
              : http.post(url, headers: _headersWithUser(), body: payload))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) data = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      if ((response.statusCode == 200 || response.statusCode == 201) && data['success'] == true) {
        return {
          'success': true,
          'reassigned': data['reassigned'] == true,
          'request': data['request'],
          'assignment': data['assignment'],
          'message': data['message'] ?? 'Patient reassigned successfully.',
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'code': data['code']?.toString(),
        'requiresConfirmation': data['requiresConfirmation'] == true,
        'isAvailable': data['isAvailable'],
        'doctorName': data['doctorName']?.toString(),
        'message': data['message']?.toString() ?? 'Failed to reassign patient.',
      };
    } catch (e) {
      debugPrint('Reassign patient API notice: $e');
      return {'success': false, 'message': 'Network error while reassigning patient.'};
    }
  }

  /// Fetch immutable patient assignment history with filtering
  Future<Map<String, dynamic>> fetchAssignmentHistory({
    String? patientId,
    String? dentistId,
    String? districtId,
    String? assignedBy,
    String? assignmentSource,
    String? status,
    int page = 1,
    int limit = 50,
  }) async {
    // 1. Express backend API call
    try {
      final queryParams = <String, String>{
        'page': page.toString(),
        'limit': limit.toString(),
      };
      if (patientId != null && patientId.isNotEmpty) queryParams['patientId'] = patientId;
      if (dentistId != null && dentistId.isNotEmpty) queryParams['dentistId'] = dentistId;
      if (districtId != null && districtId.isNotEmpty) queryParams['districtId'] = districtId;
      if (assignedBy != null && assignedBy.isNotEmpty) queryParams['assignedBy'] = assignedBy;
      if (assignmentSource != null && assignmentSource.isNotEmpty) queryParams['assignmentSource'] = assignmentSource;
      if (status != null && status.isNotEmpty) queryParams['status'] = status;

      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient-assignments/history')).replace(queryParameters: queryParams);
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
    } catch (e) {
      debugPrint('Fetch assignment history API notice: $e');
    }

    // Direct Supabase fallback removed: patient_assignment_history has zero client grants under Migration 09.
    return {'success': false, 'history': [], 'total': 0};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String patientId)? debugFetchAdminPatientTrackingOverride;

  /// Admin / Authorized Sub-Admin: Fetch complete 7-section per-patient tracking bundle
  Future<Map<String, dynamic>> fetchAdminPatientTracking(String patientId) async {
    final cleanId = patientId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Patient ID is required.'};
    }
    if (debugFetchAdminPatientTrackingOverride != null) {
      return debugFetchAdminPatientTrackingOverride!(cleanId);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/patients/$cleanId/tracking'));
      final response = await http
          .get(url, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (decoded is Map ? decoded['message'] : null) ?? 'Failed to load patient tracking data.',
      };
    } catch (e) {
      debugPrint('Fetch admin patient tracking error: $e');
      return {
        'success': false,
        'message': 'Unable to reach server for patient tracking details. Please try again.',
      };
    }
  }

  /// Fetch authorized signed view/download URL for a medical record
  Future<Map<String, dynamic>> fetchRecordFileAccess(String recordId) async {
    final cleanId = recordId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Record ID is required.'};
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/records/$cleanId/access'));
      final response = await http
          .get(url, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': (decoded is Map ? decoded['message'] : null) ?? 'Access denied to medical record.',
      };
    } catch (e) {
      debugPrint('Fetch record file access error: $e');
      return {'success': false, 'message': 'Failed to authorize record access.'};
    }
  }

  /// Fetch chronological timeline for a specific patient (Express-only; zero client grants under Migration 09)
  Future<List<dynamic>> fetchPatientAssignmentTimeline(String patientId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient-assignments/patient/$patientId'));
      final response = await _httpGet(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['timeline'] is List) {
          return data['timeline'];
        }
      }
    } catch (e) {
      debugPrint('Fetch patient timeline API notice: $e');
    }
    return [];
  }

  /// Fetch platform assignment statistics & KPI breakdowns
  Future<Map<String, dynamic>> fetchAssignmentStatistics() async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/reports/assignment-statistics'));
      final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['statistics'] != null) {
          return data['statistics'];
        }
      }
    } catch (e) {
      debugPrint('Fetch assignment statistics API notice: $e');
    }

    return {};
  }

  /// Fetch district-wise consolidated reports
  Future<List<dynamic>> fetchDistrictReports() async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/reports/districts'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.get(url, headers: _headersWithUser())
              : http.get(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['reports'] is List) {
          return data['reports'];
        }
      }
    } catch (e) {
      debugPrint('Fetch district reports API notice: $e');
    }

    return [];
  }

  /// Fetch authoritative server-side specialty analytics breakdown (Main Admin)
  Future<List<dynamic>> fetchSpecialtyAnalytics() async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/reports/specialties'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.get(url, headers: _headersWithUser())
              : http.get(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['report'] is List) {
          return data['report'];
        }
      }
    } catch (e) {
      debugPrint('Fetch specialty analytics API notice: $e');
    }

    return [];
  }

  /// Admin: Mark Patient Problem Request as Reviewed
  Future<Map<String, dynamic>> markAdminReviewed(String requestId, {String? notes}) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/problem-requests/$requestId/review'));
      final body = jsonEncode({if (notes != null) 'notes': notes});
      final client = debugHttpClient;
      final response = await (client != null
              ? client.patch(url, headers: _headers, body: body)
              : http.patch(url, headers: _headers, body: body))
          .timeout(const Duration(seconds: 35));
      return jsonDecode(response.body);
    } catch (e) {
      return {'success': false, 'message': 'Failed to mark request as reviewed.'};
    }
  }

  /// Admin: Suggest / Assign Dentist to a Patient Request
  Future<Map<String, dynamic>> suggestDentist({
    required String requestId,
    required String dentistId,
    String? notes,
    String? doctorName,
    String? doctorSpecialty,
    String? doctorClinic,
    bool confirmUnavailable = false,
    String? expectedUpdatedAt,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/problem-requests/$requestId/suggest-dentist'));
      final body = jsonEncode({
        'dentistId': dentistId,
        if (notes != null) 'notes': notes,
        if (doctorName != null) 'doctorName': doctorName,
        if (doctorSpecialty != null) 'doctorSpecialty': doctorSpecialty,
        if (doctorClinic != null) 'doctorClinic': doctorClinic,
        if (confirmUnavailable) 'confirmUnavailable': true,
        if (expectedUpdatedAt != null && expectedUpdatedAt.trim().isNotEmpty)
          'expectedUpdatedAt': expectedUpdatedAt.trim(),
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.post(url, headers: _headers, body: body)
              : http.post(url, headers: _headers, body: body))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> decoded = {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) {
          decoded = Map<String, dynamic>.from(raw);
        }
      } catch (_) {}
      final isOk = response.statusCode >= 200 &&
          response.statusCode < 300 &&
          decoded['success'] == true;
      return {
        ...decoded,
        'success': isOk,
        'statusCode': response.statusCode,
        if (!isOk && (decoded['message'] == null || decoded['message'].toString().trim().isEmpty))
          'message': 'Failed to assign doctor (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to assign doctor: $e'};
    }
  }

  /// Admin / Coordinator: Update 6-stage coordinator status and append follow-up note
  Future<Map<String, dynamic>> updateCoordinatorStatus({
    required String requestId,
    required String status,
    String? followUpNote,
    String? coordinatorId,
    String? coordinatorName,
    String? doctorId,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/problem-requests/$requestId/coordinator-status'));
      final response = await _httpPatch(
        url,
        headers: _headers,
        body: jsonEncode({
          'status': status,
          if (followUpNote != null && followUpNote.trim().isNotEmpty) 'followUpNote': followUpNote.trim(),
          if (coordinatorId != null) 'coordinatorId': coordinatorId,
          if (coordinatorName != null) 'coordinatorName': coordinatorName,
          if (doctorId != null) 'doctorId': doctorId,
        }),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Failed to update coordinator status (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to update coordinator status.'};
    }
  }

  /// Dentist: Accept Problem Request / Referral & Confirm Slot
  Future<Map<String, dynamic>> acceptProblemRequest({
    required String requestId,
    String? timeSlot,
    String? date,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/problem-requests/$requestId/accept'));
      final body = jsonEncode({
        if (timeSlot != null) 'timeSlot': timeSlot,
        if (date != null) 'date': date,
      });
      final client = debugHttpClient;
      final response = await (client != null
              ? client.patch(url, headers: _headers, body: body)
              : http.patch(url, headers: _headers, body: body))
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      if (response.statusCode == 200 && decoded is Map && decoded['success'] == true) {
        return Map<String, dynamic>.from(decoded);
      }
      return {
        if (decoded is Map) ...Map<String, dynamic>.from(decoded),
        'success': false,
        'statusCode': response.statusCode,
        'message': (decoded is Map ? decoded['message']?.toString() : null) ??
            'Failed to accept consultation request (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('Accept problem request API error: $e');
      return {'success': false, 'message': 'Unable to accept consultation request right now.'};
    }
  }

  /// Dentist: Accept Appointment Request [PENDING -> CONFIRMED]
  Future<Map<String, dynamic>> acceptAppointment(String appointmentId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/accept'));
      http.Response response;
      try {
        response = await _httpPatch(url, headers: _headers).timeout(const Duration(seconds: 35));
      } catch (_) {
        response = await _httpPut(url, headers: _headers).timeout(const Duration(seconds: 35));
      }
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to accept appointment.',
      };
    } catch (e) {
      debugPrint('Accept appointment API notice: $e');
      // Direct Supabase appointments UPDATE fallback removed (revoked under Migration 09).
      return {'success': false, 'message': 'Unable to accept appointment right now. Server unreachable.'};
    }
  }

  /// Dentist: Reject Appointment Request [PENDING -> REJECTED]
  Future<Map<String, dynamic>> rejectAppointment(String appointmentId, {String? reason}) async {
    final bodyJson = jsonEncode({if (reason != null) 'reason': reason});
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/reject'));
      http.Response response;
      try {
        response = await _httpPatch(url, headers: _headers, body: bodyJson).timeout(const Duration(seconds: 35));
      } catch (_) {
        response = await _httpPut(url, headers: _headers, body: bodyJson).timeout(const Duration(seconds: 35));
      }
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to reject appointment.',
      };
    } catch (e) {
      debugPrint('Reject appointment API notice: $e');
      // Direct Supabase appointments UPDATE fallback removed (revoked under Migration 09).
      return {'success': false, 'message': 'Unable to reject appointment right now. Server unreachable.'};
    }
  }

  /// Patient / Dentist: Reschedule Appointment [-> RESCHEDULED]
  Future<Map<String, dynamic>> rescheduleAppointment({
    required String appointmentId,
    required String date,
    required String timeSlot,
  }) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/reschedule'));
      final response = await _httpPatch(
        url,
        headers: _headers,
        body: jsonEncode({'date': date, 'timeSlot': timeSlot}),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      final resData = decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if ((response.statusCode == 200 || response.statusCode == 201) && resData['success'] == true) {
        return resData;
      }
      return {
        ...resData,
        'success': false,
        'statusCode': response.statusCode,
        'message': resData['message']?.toString() ?? 'Failed to reschedule appointment.',
      };
    } catch (e) {
      debugPrint('Reschedule appointment API notice: $e');
      // Direct Supabase appointments UPDATE fallback removed (revoked under Migration 09).
      return {'success': false, 'message': 'Unable to reschedule appointment right now. Server unreachable.'};
    }
  }

  /// Patient / Dentist: Cancel Appointment [-> CANCELLED]
  Future<Map<String, dynamic>> cancelAppointment(String appointmentId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/cancel'));
      final response = await _httpPatch(url, headers: _headers).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      final resData = decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if ((response.statusCode == 200 || response.statusCode == 201) && resData['success'] == true) {
        return resData;
      }
      return {
        ...resData,
        'success': false,
        'statusCode': response.statusCode,
        'message': resData['message']?.toString() ?? 'Failed to cancel appointment.',
      };
    } catch (e) {
      debugPrint('Cancel appointment API notice: $e');
      // Direct Supabase appointments UPDATE fallback removed (revoked under Migration 09).
      return {'success': false, 'message': 'Unable to cancel appointment right now. Server unreachable.'};
    }
  }

  /// Doctor / Clinic / Admin: Delete (soft-delete / cancel & release slot) Appointment [DELETE /appointments/:id]
  Future<Map<String, dynamic>> deleteAppointment(String appointmentId) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId'),
      );
      final response = await _httpDelete(url, headers: _headers)
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : <String, dynamic>{};
      final resData = decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
      if ((response.statusCode == 200 || response.statusCode == 201) && resData['success'] == true) {
        return resData;
      }
      return {
        ...resData,
        'success': false,
        'statusCode': response.statusCode,
        'message': resData['message']?.toString() ?? 'Failed to delete appointment.',
      };
    } catch (e) {
      debugPrint('Delete appointment API notice: $e');
      return {'success': false, 'message': 'Unable to delete appointment right now. Server unreachable.'};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String appointmentId,
  })? debugCompleteConsultationOverride;

  /// Dentist: Complete Consultation [CONFIRMED / ACCEPTED / IN_PROGRESS / DELAYED -> COMPLETED]
  Future<Map<String, dynamic>> completeConsultation({
    required String appointmentId,
    String? symptoms,
    String? diagnosis,
    String? treatmentNotes,
    String? treatmentPlan,
    String? followUpDate,
    List<Map<String, dynamic>>? prescriptions,
    List<String>? attachments,
  }) async {
    final override = debugCompleteConsultationOverride;
    if (override != null) {
      return override(appointmentId: appointmentId);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/complete'));
      final response = await http
          .patch(
            url,
            headers: _headers,
            body: jsonEncode({
              if (symptoms != null) 'symptoms': symptoms,
              if (diagnosis != null) 'diagnosis': diagnosis,
              if (treatmentNotes != null) 'treatmentNotes': treatmentNotes,
              if (treatmentPlan != null) 'treatmentPlan': treatmentPlan,
              if (followUpDate != null) 'followUpDate': followUpDate,
              if (prescriptions != null) 'prescriptions': prescriptions,
              if (attachments != null) 'attachments': attachments,
            }),
          )
          .timeout(const Duration(seconds: 35));

      Map<String, dynamic> resData = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          resData = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}

      if (response.statusCode == 200) {
        AnalyticsService.logConsultationCompleted(appointmentId: appointmentId);
        return {
          'success': true,
          ...resData,
        };
      }
      return {
        ...resData,
        'success': false,
        'statusCode': response.statusCode,
        'message': (resData['message'] ?? 'Failed to complete consultation (HTTP ${response.statusCode}).').toString(),
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to complete consultation. Please check your connection and retry.'};
    }
  }

  /// Fetch centralized hybrid scheduling rules (durations, buffers, intervals, thresholds)
  Future<Map<String, dynamic>> fetchSchedulingRules() async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/scheduling/rules'));
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['rules'] is Map) {
          BookingRulesConfig.applyFromJson(Map<String, dynamic>.from(data['rules'] as Map));
        }
        return Map<String, dynamic>.from(data);
      }
    } catch (e) {
      debugPrint('Fetch scheduling rules notice: $e');
    }
    return {'success': true, 'rules': BookingRulesConfig.toJson()};
  }

  /// Admin: Update hybrid scheduling duration & buffer rules
  Future<Map<String, dynamic>> updateSchedulingRules(Map<String, dynamic> rules) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/scheduling/rules'));
      final response = await http
          .put(uri, headers: _headers, body: jsonEncode(rules))
          .timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true && data['rules'] is Map) {
        BookingRulesConfig.applyFromJson(Map<String, dynamic>.from(data['rules'] as Map));
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'message': data['message'] ?? 'Failed to update scheduling rules.',
      };
    } catch (_) {
      BookingRulesConfig.applyFromJson(rules);
      return {'success': true, 'rules': BookingRulesConfig.toJson(), 'localOnly': true};
    }
  }

  /// Admin: Live hybrid doctor calendar monitor & pending reschedule requests
  Future<Map<String, dynamic>> fetchLiveSchedulingStatus({String? date}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/scheduling/live-status')).replace(
        queryParameters: (date != null && date.trim().isNotEmpty) ? {'date': date.trim()} : null,
      );
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['rules'] is Map) {
          BookingRulesConfig.applyFromJson(Map<String, dynamic>.from(data['rules'] as Map));
        }
        return Map<String, dynamic>.from(data);
      }
    } catch (e) {
      debugPrint('Fetch live scheduling status notice: $e');
    }
    return {
      'success': false,
      'doctors': const [],
      'pendingRescheduleRequests': const [],
      'rules': BookingRulesConfig.toJson(),
    };
  }

  /// Doctor/Admin: Start consultation (updates live doctor status to Busy – Online/In-Person Consultation)
  Future<Map<String, dynamic>> startConsultation(String appointmentId) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/start'));
      final response = await _httpPatch(uri, headers: _headers).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to start consultation.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to start consultation: $e'};
    }
  }

  /// Doctor/Admin: Mark consultation delayed & alert next patient + Admin
  Future<Map<String, dynamic>> markConsultationDelayed(String appointmentId, {int delayMinutes = 15}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/delay'));
      final response = await _httpPatch(
        uri,
        headers: _headers,
        body: jsonEncode({'delayMinutes': delayMinutes}),
      ).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to mark consultation delay.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to mark consultation delay: $e'};
    }
  }

  /// Doctor/Admin: Mark patient no-show and release slot
  Future<Map<String, dynamic>> markPatientNoShow(String appointmentId) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/no-show'));
      final response = await _httpPatch(uri, headers: _headers).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to mark patient no-show.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to mark patient no-show: $e'};
    }
  }

  /// Patient: Respond to doctor delay (WAIT, REQUEST_RESCHEDULE, SWITCH_DOCTOR)
  Future<Map<String, dynamic>> submitPatientDelayResponse({
    required String appointmentId,
    required String action,
    String? requestedDate,
    String? requestedTimeSlot,
    String? reason,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/$appointmentId/delay-response'));
      final response = await _httpPost(
        uri,
        headers: _headers,
        body: jsonEncode({
          'action': action,
          if (requestedDate != null) 'requestedDate': requestedDate,
          if (requestedTimeSlot != null) 'requestedTimeSlot': requestedTimeSlot,
          if (reason != null) 'reason': reason,
        }),
      ).timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 && data['success'] == true) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': data['message'] ?? 'Failed to submit delay response.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to submit response: $e'};
    }
  }

  /// Admin/Doctor: Manually block an individual time slot on a date
  Future<Map<String, dynamic>> blockDoctorTimeSlot({
    required String dentistId,
    required String date,
    required String startTime,
    String? endTime,
    String reason = 'Blocked by Admin',
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/block-slot'));
      final response = await http
          .post(
            uri,
            headers: _headers,
            body: jsonEncode({
              'dentistId': dentistId,
              'date': date.contains('T') ? date.split('T').first : date,
              'startTime': startTime,
              if (endTime != null) 'endTime': endTime,
              'reason': reason,
            }),
          )
          .timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(jsonDecode(response.body));
    } catch (e) {
      return {'success': false, 'message': 'Failed to block time slot: $e'};
    }
  }

  /// Admin/Doctor: Unblock an individual time slot on a date
  Future<Map<String, dynamic>> unblockDoctorTimeSlot({
    required String dentistId,
    required String date,
    required String startTime,
  }) async {
    try {
      final cleanDate = date.contains('T') ? date.split('T').first : date;
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/block-slot')).replace(
        queryParameters: {'dentistId': dentistId, 'date': cleanDate, 'startTime': startTime},
      );
      final response = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(jsonDecode(response.body));
    } catch (e) {
      return {'success': false, 'message': 'Failed to unblock time slot: $e'};
    }
  }

  /// Admin: Verify Dentist Status
  Future<Map<String, dynamic>> verifyDentist(String dentistId, String status, {String? notes}) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/dentists/$dentistId/verify'));
      final response = await http.patch(
        url,
        headers: _headers,
        body: jsonEncode({'status': status, if (notes != null) 'notes': notes}),
      ).timeout(const Duration(seconds: 35));
      return jsonDecode(response.body);
    } catch (e) {
      return {'success': false, 'message': 'Failed to update doctor verification status.'};
    }
  }

  /// Admin: Verify Clinic Status
  Future<Map<String, dynamic>> verifyClinic(String clinicId, String status, {String? notes}) async {
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/clinics/$clinicId/verify'));
      final response = await http.patch(
        url,
        headers: _headers,
        body: jsonEncode({'status': status, if (notes != null) 'notes': notes}),
      ).timeout(const Duration(seconds: 35));
      return jsonDecode(response.body);
    } catch (e) {
      return {'success': false, 'message': 'Failed to update clinic verification status.'};
    }
  }

  // ─────────────────────────────────────────────
  // REFERRAL MANAGEMENT & ORGANIC GROWTH
  // ─────────────────────────────────────────────

  /// Patient: Fetch My Referrals & Stats
  Future<Map<String, dynamic>> fetchMyReferrals({
    String? userId,
    String? userPhone,
    String? referralCode,
    int? page,
    int? limit,
  }) async {
    // 1. Primary Express backend API attempt
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, Map<String, dynamic> rawData, bool ok})> loadPage(int targetPage) async {
        final baseUri = Uri.parse(ApiConstants.myReferrals);
        final qp = <String, String>{
          ...baseUri.queryParameters,
          if (userId != null && userId.isNotEmpty) 'userId': userId,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        };
        final url = qp.isEmpty ? baseUri : baseUri.replace(queryParameters: qp);
        final response = await http.get(
          url,
          headers: {
            ..._headers,
            if (userId != null) 'x-user-id': userId,
          },
        ).timeout(const Duration(seconds: 35));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data is Map && data['success'] == true && data['referrals'] is List) {
            ApiPaginationMeta? meta;
            if (data['pagination'] is Map) {
              meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
              _recordPagination('my_referrals', data['pagination']);
            }
            return (
              items: List<dynamic>.from(data['referrals'] as List),
              meta: meta,
              rawData: Map<String, dynamic>.from(data),
              ok: true,
            );
          }
        }
        return (items: <dynamic>[], meta: null, rawData: <String, dynamic>{}, ok: false);
      }

      final first = await loadPage(page ?? 1);
      if (first.ok) {
        final allItems = (page != null && page > 0)
            ? first.items
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: first.items,
                firstPageMeta: first.meta,
                idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final r = await loadPage(nextPage);
                  return (items: r.items, meta: r.meta);
                },
              );
        return {
          ...first.rawData,
          'referrals': allItems,
          'count': allItems.length,
        };
      }
    } catch (e) {
      debugPrint('⚠️ Express fetch my referrals notice: $e');
    }

    // 2. Direct 24/7 Supabase Cloud Resolution Fallback
    final client = SupabaseService.safeClient;
    if (client == null) {
      return {'success': false, 'referrals': const <dynamic>[]};
    }
    try {
      final authUser = client.auth.currentUser;
      final effectiveUserId = userId ?? authUser?.id ?? '';

      // Fetch safe user columns only to resolve referrals
      final allUsersRes = await client.from('users').select(_safeUsersSelectColumns);
      final allUsers = List<Map<String, dynamic>>.from(allUsersRes);

      // Find current patient user record
      Map<String, dynamic>? currentUserMap;
      if (effectiveUserId.isNotEmpty) {
        for (final u in allUsers) {
          if (u['id']?.toString() == effectiveUserId) {
            currentUserMap = u;
            break;
          }
        }
      }
      if (currentUserMap == null && userPhone != null && userPhone.isNotEmpty) {
        for (final u in allUsers) {
          if ((u['phone'] ?? '').toString().contains(userPhone)) {
            currentUserMap = u;
            break;
          }
        }
      }

      final curName = currentUserMap?['name']?.toString() ?? 'Patient';
      final curPhone = currentUserMap?['phone']?.toString() ?? '';
      final myPrefix = curName.length >= 3 ? curName.substring(0, 3).toUpperCase() : curName.toUpperCase();
      final myPhoneSuffix = curPhone.length >= 4 ? curPhone.substring(curPhone.length - 4) : '2026';
      final myGeneratedCode = referralCode ?? 'DG-$myPrefix$myPhoneSuffix';

      // Find all users who were referred by this user's code, phone, or id
      final referredUsers = <Map<String, dynamic>>[];
      for (final u in allUsers) {
        if (u['id']?.toString() == effectiveUserId) continue; // Skip self

        String refBy = (u['referral_code'] ?? '').toString().toUpperCase().trim();
        String refId = '';
        if (u['device_token'] != null && u['device_token'].toString().startsWith('{')) {
          try {
            final meta = jsonDecode(u['device_token'].toString());
            if (meta['referred_by_code'] != null) {
              refBy = meta['referred_by_code'].toString().toUpperCase().trim();
            }
            if (meta['referrer_id'] != null) {
              refId = meta['referrer_id'].toString();
            }
          } catch (_) {}
        }

        final isMatch = (refBy.isNotEmpty && refBy == myGeneratedCode.toUpperCase()) ||
            (curPhone.isNotEmpty && refBy == curPhone) ||
            (effectiveUserId.isNotEmpty && (refBy == effectiveUserId || refId == effectiveUserId));

        if (isMatch) {
          referredUsers.add(u);
        }
      }

      // Fetch appointments & problem requests to evaluate live status (projected columns only)
      final allAppts = await client
          .from('appointments')
          .select('id, patient_id, patient_phone, status')
          .catchError((_) => []);
      final allProblems = await client
          .from('patient_problem_requests')
          .select('id, patient_id, patient_phone')
          .catchError((_) => []);

      final referralsList = <Map<String, dynamic>>[];
      int registeredCount = 0;
      int consultationsCount = 0;

      for (final refUser in referredUsers) {
        final rId = refUser['id']?.toString() ?? '';
        final rName = refUser['name']?.toString() ?? 'Friend';
        final rPhone = refUser['phone']?.toString() ?? '';
        final rCreatedAt = refUser['created_at']?.toString() ?? DateTime.now().toIso8601String();

        bool hasBooked = false;
        bool hasCompleted = false;

        for (final a in allAppts) {
          if (a['patient_id']?.toString() == rId || a['patient_phone']?.toString() == rPhone) {
            final st = (a['status'] ?? '').toString().toUpperCase();
            if (st == 'COMPLETED') {
              hasCompleted = true;
            } else {
              hasBooked = true;
            }
          }
        }
        if (!hasBooked && !hasCompleted) {
          for (final p in allProblems) {
            if (p['patient_id']?.toString() == rId || p['patient_phone']?.toString() == rPhone) {
              hasBooked = true;
            }
          }
        }

        String status = 'REGISTERED';
        if (hasCompleted) {
          status = 'CONSULTATION_COMPLETED';
          consultationsCount++;
        } else if (hasBooked) {
          status = 'CONSULTATION_BOOKED';
        }
        registeredCount++;

        referralsList.add({
          'id': rId,
          'referrerId': effectiveUserId,
          'referrerName': curName,
          'referrerPhone': curPhone,
          'referredUserId': rId,
          'referredUserName': rName,
          'referredUserPhone': rPhone,
          'referralCode': myGeneratedCode,
          'status': status,
          'createdAt': rCreatedAt,
        });
      }

      return {
        'success': true,
        'referralCode': myGeneratedCode,
        'stats': {
          'totalReferred': registeredCount,
          'registeredUsers': registeredCount,
          'consultationsCompleted': consultationsCount,
        },
        'referrals': referralsList,
      };
    } catch (supaErr) {
      debugPrint('⚠️ Supabase direct referral resolution notice: $supaErr');
      return {'success': false, 'message': supaErr.toString()};
    }
  }

  /// Test-only hook so widget tests can supply admin referrals without a backend.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? debugAdminReferralsOverride;

  /// Admin: Fetch All Platform Referrals (Comprehensive: Dedicated Referrals + Fallback Payloads + Growth Invites)
  Future<Map<String, dynamic>> fetchAllReferralsAdmin({int? page, int? limit}) async {
    final override = debugAdminReferralsOverride;
    if (override != null) return override();

    // 1. Primary Express Backend Call
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, Map<String, dynamic> rawData, int statusCode})> loadPage(int targetPage) async {
        final baseUri = Uri.parse(ApiConstants.allReferralsAdmin);
        final qp = <String, String>{
          ...baseUri.queryParameters,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        };
        final url = qp.isEmpty ? baseUri : baseUri.replace(queryParameters: qp);
        final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, rawData: <String, dynamic>{}, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        if (data is Map && data['success'] == true && data['referrals'] is List) {
          ApiPaginationMeta? meta;
          if (data['pagination'] is Map) {
            meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
            _recordPagination('admin_referrals', data['pagination']);
          }
          return (
            items: List<dynamic>.from(data['referrals'] as List),
            meta: meta,
            rawData: Map<String, dynamic>.from(data),
            statusCode: 200,
          );
        }
        return (items: <dynamic>[], meta: null, rawData: <String, dynamic>{}, statusCode: 200);
      }

      final first = await loadPage(page ?? 1);
      if (first.statusCode == 401 || first.statusCode == 403) {
        return {'success': false, 'statusCode': first.statusCode, 'referrals': const <dynamic>[]};
      }
      if (first.statusCode == 200 && first.rawData.isNotEmpty) {
        final allItems = (page != null && page > 0)
            ? first.items
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: first.items,
                firstPageMeta: first.meta,
                idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final r = await loadPage(nextPage);
                  return (items: r.items, meta: r.meta);
                },
              );
        return {
          ...first.rawData,
          'referrals': allItems,
          'count': allItems.length,
        };
      }
    } catch (e) {
      debugPrint('⚠️ Express admin referrals notice: $e');
    }

    // Never bypass backend district enforcement for Sub-Admin sessions
    final sessRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole.contains('sub-admin') || sessRole.contains('subadmin') || sessRole.contains('sub_admin')) {
      return {'success': true, 'referrals': const <dynamic>[]};
    }

    // 2. Direct Supabase Cloud Dual-Mode Fallback
    final client = SupabaseService.safeClient;
    if (client == null) {
      return {'success': false, 'message': 'Unable to fetch referrals.'};
    }
    try {
      final referralsList = <Map<String, dynamic>>[];
      final seenIds = <String>{};

      // Tier A: Query dedicated 'referrals' table in Supabase
      try {
        dynamic res;
        try {
          res = await client
              .from('referrals')
              .select('*, doctor:dentists!doctor_id(id, speciality, qualifications, users(name, email, phone), clinics(clinic_name, location)), referrer:users!referrer_patient_id(id, name, phone, email)')
              .order('created_at', ascending: false);
        } catch (_) {
          res = await client
              .from('referrals')
              .select('*')
              .order('created_at', ascending: false);
        }

        if (res.isNotEmpty) {
          for (final row in res) {
            final id = row['id']?.toString() ?? '';
            if (id.isNotEmpty) seenIds.add(id);

            String docName = 'Specialist';
            String docSpecialty = row['required_specialist']?.toString() ?? 'General Dentistry';
            String clinicName = 'GS HEALTH Clinic';
            String clinicLoc = '';
            if (row['doctor'] is Map) {
              final dMap = row['doctor'] as Map;
              if (dMap['users'] is Map && dMap['users']['name'] != null) {
                docName = dMap['users']['name'].toString();
              }
              if (dMap['speciality'] != null) docSpecialty = dMap['speciality'].toString();
              if (dMap['clinics'] is Map) {
                if (dMap['clinics']['clinic_name'] != null) clinicName = dMap['clinics']['clinic_name'].toString();
                if (dMap['clinics']['location'] != null) clinicLoc = dMap['clinics']['location'].toString();
              }
            }
            if (!docName.startsWith('Dr.') && !docName.startsWith('Dr ')) {
              docName = 'Dr. $docName';
            }

            String refName = 'Patient Referrer';
            String refPhone = '';
            String refEmail = '';
            if (row['referrer'] is Map) {
              final rMap = row['referrer'] as Map;
              if (rMap['name'] != null) refName = rMap['name'].toString();
              if (rMap['phone'] != null) refPhone = rMap['phone'].toString();
              if (rMap['email'] != null) refEmail = rMap['email'].toString();
            }

            referralsList.add({
              'id': id,
              'referralId': id,
              'referrerPatientId': row['referrer_patient_id'] ?? row['referrer_id'] ?? '',
              'referrerPatientName': refName,
              'referrerPatientPhone': refPhone,
              'referrerPatientEmail': refEmail,
              'referrerName': refName,
              'referrerPhone': refPhone,

              'referredPatientId': row['referred_patient_id'] ?? row['referred_user_id'],
              'referredPatientName': row['referred_patient_name'] ?? 'Referred Patient',
              'referredPatientMobile': row['referred_patient_mobile'] ?? '',
              'referredUserName': row['referred_patient_name'] ?? 'Referred Patient',
              'referredUserPhone': row['referred_patient_mobile'] ?? '',
              'referredPatientAge': row['referred_patient_age'] ?? '',
              'referredPatientGender': row['referred_patient_gender'] ?? '',
              'referredPatientCity': row['referred_patient_city'] ?? '',
              'referredPatientPincode': row['referred_patient_pincode'] ?? '',
              'referredPatientLocation': row['referred_patient_location'] ?? '',

              'requiredSpecialist': row['required_specialist'] ?? docSpecialty,
              'clinicalComplaint': row['clinical_complaint'] ?? '',

              'doctorId': row['doctor_id'] ?? row['assigned_doctor_id'] ?? '',
              'doctorName': docName,
              'doctorSpecialty': docSpecialty,
              'doctorClinicName': clinicName,
              'doctorLocation': clinicLoc,
              'assignedDoctorName': docName,
              'assignedClinicName': clinicName,

              'status': row['status'] ?? 'Pending',
              'rejectionReason': row['rejection_reason'],
              'whatsappStatus': row['whatsapp_status'] ?? 'NotSent',
              'referralDate': row['referral_date'] ?? row['created_at'] ?? DateTime.now().toIso8601String(),
              'createdAt': row['created_at'] ?? DateTime.now().toIso8601String(),
              'referralCode': row['referral_code'] ?? 'PATIENT-DIRECT',
            });
          }
        }
      } catch (_) {}

      // Tier B: Query fallback 'patient_problem_requests' where admin_notes contains REFERRAL_PAYLOAD:
      try {
        final probRes = await client
            .from('patient_problem_requests')
            .select('*')
            .ilike('admin_notes', 'REFERRAL_PAYLOAD:%')
            .order('created_at', ascending: false);

        if (probRes.isNotEmpty) {
          for (final row in probRes) {
            final id = row['id']?.toString() ?? '';
            if (seenIds.contains(id)) continue;
            seenIds.add(id);

            Map<String, dynamic> payload = {};
            try {
              final raw = (row['admin_notes'] ?? '').toString().replaceFirst('REFERRAL_PAYLOAD:', '').trim();
              payload = jsonDecode(raw);
            } catch (_) {}

            final isAccepted = (row['status'] ?? '').toString().toUpperCase() == 'CONFIRMED';
            final isRejected = (row['status'] ?? '').toString().toUpperCase() == 'REJECTED';
            final status = isAccepted ? 'Accepted' : (isRejected ? 'Rejected' : 'Pending');

            referralsList.add({
              'id': id,
              'referralId': id,
              'referrerPatientId': payload['referrerPatientId'] ?? row['patient_id'] ?? '',
              'referrerPatientName': payload['referrerPatientName'] ?? 'Patient Referrer',
              'referrerPatientPhone': payload['referrerPatientPhone'] ?? '',
              'referrerPatientEmail': payload['referrerPatientEmail'] ?? '',
              'referrerName': payload['referrerPatientName'] ?? 'Patient Referrer',
              'referrerPhone': payload['referrerPatientPhone'] ?? '',

              'referredPatientId': row['patient_id'],
              'referredPatientName': payload['referredPatientName'] ?? row['patient_name'] ?? 'Referred Patient',
              'referredPatientMobile': payload['referredPatientMobile'] ?? row['patient_phone'] ?? '',
              'referredUserName': payload['referredPatientName'] ?? row['patient_name'] ?? 'Referred Patient',
              'referredUserPhone': payload['referredPatientMobile'] ?? row['patient_phone'] ?? '',
              'referredPatientAge': payload['referredPatientAge'] ?? '',
              'referredPatientGender': payload['referredPatientGender'] ?? '',
              'referredPatientCity': payload['referredPatientCity'] ?? row['city'] ?? '',
              'referredPatientPincode': payload['referredPatientPincode'] ?? row['pincode'] ?? '',
              'referredPatientLocation': payload['referredPatientLocation'] ?? row['city'] ?? '',

              'requiredSpecialist': payload['requiredSpecialist'] ?? row['problem_category'] ?? 'Specialist Consultation',
              'clinicalComplaint': payload['clinicalComplaint'] ?? row['description'] ?? '',

              'doctorId': payload['doctorId'] ?? '',
              'doctorName': payload['doctorName'] ?? 'Dr. Specialist',
              'doctorSpecialty': payload['requiredSpecialist'] ?? 'Specialist Consultation',
              'doctorClinicName': payload['doctorClinicName'] ?? 'GS HEALTH Partner Clinic',
              'doctorLocation': payload['doctorLocation'] ?? '',
              'assignedDoctorName': payload['doctorName'] ?? 'Dr. Specialist',

              'status': status,
              'rejectionReason': payload['rejectionReason'],
              'whatsappStatus': payload['whatsappStatus'] ?? 'NotSent',
              'referralDate': row['created_at'] ?? DateTime.now().toIso8601String(),
              'createdAt': row['created_at'] ?? DateTime.now().toIso8601String(),
              'referralCode': 'DIRECT-CARE',
            });
          }
        }
      } catch (_) {}

      // Tier C: Also include peer referral attribution users (if any)
      try {
        final allUsersRes = await client.from('users').select(_safeUsersSelectColumns);
        final allUsers = List<Map<String, dynamic>>.from(allUsersRes);

        for (final u in allUsers) {
          String refBy = (u['referral_code'] ?? '').toString().toUpperCase().trim();
          String refId = '';
          if (u['device_token'] != null && u['device_token'].toString().startsWith('{')) {
            try {
              final meta = jsonDecode(u['device_token'].toString());
              if (meta['referred_by_code'] != null) refBy = meta['referred_by_code'].toString().toUpperCase().trim();
              if (meta['referrer_id'] != null) refId = meta['referrer_id'].toString();
            } catch (_) {}
          }

          final uId = u['id']?.toString() ?? '';
          if ((refBy.isNotEmpty || refId.isNotEmpty) && !seenIds.contains(uId)) {
            seenIds.add(uId);

            Map<String, dynamic>? referrer = allUsers.firstWhere(
              (r) => r['id']?.toString() == refId ||
                     (r['name'] != null && refBy.contains(r['name'].toString().substring(0, 1).toUpperCase())) ||
                     (r['phone'] != null && refBy.endsWith(r['phone'].toString().substring(r['phone'].toString().length >= 4 ? r['phone'].toString().length - 4 : 0))),
              orElse: () => <String, dynamic>{'name': 'Referring Patient', 'phone': ''},
            );

            referralsList.add({
              'id': uId,
              'referrerId': referrer['id'] ?? refId,
              'referrerPatientId': referrer['id'] ?? refId,
              'referrerPatientName': referrer['name'] ?? 'Referring Patient',
              'referrerPatientPhone': referrer['phone'] ?? '',
              'referrerName': referrer['name'] ?? 'Referring Patient',
              'referrerPhone': referrer['phone'] ?? '',
              'referredUserId': uId,
              'referredPatientId': uId,
              'referredUserName': u['name'] ?? 'Registered Patient',
              'referredPatientName': u['name'] ?? 'Registered Patient',
              'referredUserPhone': u['phone'] ?? '',
              'referredPatientMobile': u['phone'] ?? '',
              'referredPatientCity': u['city'] ?? '',
              'referredPatientPincode': u['pincode'] ?? '',
              'referredPatientLocation': u['city'] ?? '',
              'requiredSpecialist': 'General Consultation',
              'clinicalComplaint': 'Platform Referral Registration',
              'referralCode': refBy,
              'status': 'REGISTERED',
              'whatsappStatus': 'NotSent',
              'createdAt': u['created_at'] ?? DateTime.now().toIso8601String(),
              'referralDate': u['created_at'] ?? DateTime.now().toIso8601String(),
            });
          }
        }
      } catch (_) {}

      return {'success': true, 'referrals': referralsList};
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Admin: Fetch Growth Analytics
  Future<Map<String, dynamic>> fetchAdminReferralAnalytics() async {
    try {
      final url = Uri.parse(ApiConstants.referralAnalytics);
      final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 401 || response.statusCode == 403) {
        return {'success': false, 'statusCode': response.statusCode};
      }
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['success'] == true && data['analytics'] != null) {
          return data;
        }
      }
    } catch (e) {
      debugPrint('⚠️ Express referral analytics notice: $e');
    }

    // Direct Supabase Fallback for Analytics
    try {
      final allRefRes = await fetchAllReferralsAdmin();
      final list = (allRefRes['referrals'] as List?) ?? [];

      final total = list.length;
      final registered = list.length;
      final completed = list.where((r) => r['status'] == 'CONSULTATION_COMPLETED').length;
      final booked = list.where((r) => r['status'] == 'CONSULTATION_BOOKED').length;

      final Map<String, Map<String, dynamic>> referrersMap = {};
      for (final r in list) {
        final code = (r['referralCode'] ?? '').toString();
        final name = (r['referrerName'] ?? 'Patient').toString();
        final phone = (r['referrerPhone'] ?? '').toString();
        final id = (r['referrerId'] ?? code).toString();

        if (!referrersMap.containsKey(id)) {
          referrersMap[id] = {
            'userId': id,
            'name': name,
            'phone': phone,
            'referralCode': code,
            'totalReferred': 0,
            'registeredUsers': 0,
            'consultationsCompleted': 0,
          };
        }
        referrersMap[id]!['totalReferred'] = (referrersMap[id]!['totalReferred'] as int) + 1;
        referrersMap[id]!['registeredUsers'] = (referrersMap[id]!['registeredUsers'] as int) + 1;
        if (r['status'] == 'CONSULTATION_COMPLETED') {
          referrersMap[id]!['consultationsCompleted'] = (referrersMap[id]!['consultationsCompleted'] as int) + 1;
        }
      }

      final topReferrers = referrersMap.values.toList();
      topReferrers.sort((a, b) => (b['totalReferred'] as int).compareTo(a['totalReferred'] as int));

      return {
        'success': true,
        'analytics': {
          'totalReferrals': total,
          'registeredUsers': registered,
          'consultationsCompleted': completed,
          'consultationsBooked': booked,
          'topReferrers': topReferrers,
        }
      };
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  // ─────────────────────────────────────────────
  // COMPLETE "REFER A PATIENT" SYSTEM (PATIENT -> PATIENT -> DOCTOR)
  // ─────────────────────────────────────────────

  /// Test-only hook to simulate unified doctor + clinic referral search.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String query,
    String specialty,
  })? debugSearchReferralTargetsOverride;

  /// Unified backend search for Refer a Friend: searches doctors (name, speciality, clinic,
  /// pincode, address, registered/clinic mobile) AND clinics (name, pincode, address, associated doctors),
  /// with resilient fallback to `/dentists?search=...` when `/referrals/search` encounters transient issues.
  Future<Map<String, dynamic>> searchReferralTargets({
    required String query,
    String specialty = '',
  }) async {
    final cleanQ = query.trim();
    final cleanSpec = specialty.trim();
    if (debugSearchReferralTargetsOverride != null) {
      return debugSearchReferralTargetsOverride!(query: cleanQ, specialty: cleanSpec);
    }

    try {
      final params = <String, String>{
        if (cleanQ.isNotEmpty) 'q': cleanQ,
        if (cleanSpec.isNotEmpty && cleanSpec.toLowerCase() != 'all') 'specialty': cleanSpec,
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/search')).replace(
        queryParameters: params.isEmpty ? null : params,
      );
      final response = await _httpGet(uri, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
      debugPrint('Unified referral search non-200 (${response.statusCode}); attempting fallback search.');
    } catch (e) {
      debugPrint('Unified referral search API notice: $e');
    }

    // Resilient fallback: query Express `/dentists?search=...` (supports registered doctor phones cleanly)
    try {
      final docRes = await fetchDentistsWithStatus(
        search: cleanQ.isNotEmpty ? cleanQ : null,
        specialty: (cleanSpec.isNotEmpty && cleanSpec.toLowerCase() != 'all') ? cleanSpec : null,
        includeUnavailable: false,
      );
      final docs = List<dynamic>.from((docRes['dentists'] as List?) ?? const []);
      if (docRes['success'] == true && (docRes['isAuthoritative'] == true || docs.isNotEmpty)) {
        return {
          'success': true,
          'doctors': docs,
          'clinics': const <dynamic>[],
          'fromFallback': true,
        };
      }
    } catch (_) {}

    return {
      'success': false,
      'message': 'Unable to reach search service right now.',
    };
  }

  /// Test-only hook to simulate or stub referral creation without live HTTP.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String referredPatientName,
    required String referredPatientMobile,
    required String doctorId,
    String? referrerPatientId,
  })? debugCreatePatientReferralOverride;

  /// Extended test-only hook capturing full payload including clinicId / doctorId.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      debugCreateReferralPayloadOverride;

  /// Patient: Create a Referral for another patient to a doctor or clinic
  Future<Map<String, dynamic>> createPatientReferral({
    required String referredPatientName,
    required String referredPatientMobile,
    String referredPatientEmail = '',
    String? referredPatientId,
    required String referredPatientAge,
    required String referredPatientGender,
    required String referredPatientCity,
    required String referredPatientPincode,
    required String referredPatientLocation,
    required String requiredSpecialist,
    required String clinicalComplaint,
    String referralReason = '',
    String notes = '',
    String doctorId = '',
    String clinicId = '',
    String? referrerPatientId,
    String? doctorName,
    String? doctorClinicName,
    String? doctorLocation,
    String? doctorCity,
    String? doctorPincode,
    String? doctorPhone,
    String? preferredDate,
    String? preferredTime,
    String? consultationMode,
    bool sendWhatsApp = true,
    bool? whatsappConsent,
    bool isFriendReferral = false,
    bool autoCreateReferredPatient = true,
  }) async {
    final override = debugCreatePatientReferralOverride;
    if (override != null) {
      return override(
        referredPatientName: referredPatientName,
        referredPatientMobile: referredPatientMobile,
        doctorId: doctorId,
        referrerPatientId: referrerPatientId,
      );
    }

    String currentUserId = (referrerPatientId ?? '').trim();
    if (currentUserId.isEmpty) {
      currentUserId = (SessionService().currentSession?.userId ?? '').trim();
    }
    if (currentUserId.isEmpty) {
      currentUserId = (SupabaseService.safeCurrentUser?.id ?? '').trim();
    }

    final trimmedDoctorId = doctorId.trim();
    final trimmedClinicId = clinicId.trim();
    final cleanDocName = trimmedDoctorId.isEmpty
        ? ((trimmedClinicId.isNotEmpty && doctorClinicName != null && doctorClinicName.trim().isNotEmpty)
            ? doctorClinicName.trim()
            : 'Any available specialist')
        : ((doctorName != null && doctorName.trim().isNotEmpty)
            ? (doctorName.trim().startsWith('Dr.') ? doctorName.trim() : 'Dr. ${doctorName.trim()}')
            : 'Doctor');

    final cleanAge = referredPatientAge.trim().isNotEmpty ? referredPatientAge.trim() : 'Not specified';
    final cleanGender = referredPatientGender.trim().isNotEmpty ? referredPatientGender.trim() : 'Not specified';
    final cleanCity = referredPatientCity.trim().isNotEmpty ? referredPatientCity.trim() : 'Not specified';
    final cleanPincode = referredPatientPincode.trim().isNotEmpty ? referredPatientPincode.trim() : '000000';
    final cleanLocation = referredPatientLocation.trim().isNotEmpty
        ? referredPatientLocation.trim()
        : (cleanCity != 'Not specified' ? cleanCity : 'Not specified');

    final cleanEmail = referredPatientEmail.trim();
    final rawReferredPatientId = (referredPatientId ?? '').trim();
    final lowerReferredPatientId = rawReferredPatientId.toLowerCase();
    final cleanReferredPatientId = (lowerReferredPatientId.startsWith('ref_pat_') ||
            lowerReferredPatientId.startsWith('assoc_'))
        ? ''
        : rawReferredPatientId;
    final cleanReason = referralReason.trim();
    final cleanNotes = notes.trim();
    final payload = {
      'referrerPatientId': currentUserId,
      'referrer_patient_id': currentUserId,
      if (cleanReferredPatientId.isNotEmpty) 'referredPatientId': cleanReferredPatientId,
      if (cleanReferredPatientId.isNotEmpty) 'referred_patient_id': cleanReferredPatientId,
      'referredPatientName': referredPatientName.trim(),
      'referredPatientMobile': referredPatientMobile.trim(),
      if (cleanEmail.isNotEmpty) 'referredPatientEmail': cleanEmail,
      if (cleanEmail.isNotEmpty) 'friendEmail': cleanEmail,
      if (cleanReason.isNotEmpty) 'referralReason': cleanReason,
      if (cleanNotes.isNotEmpty) 'notes': cleanNotes,
      'referredPatientAge': cleanAge,
      'referredPatientGender': cleanGender,
      'referredPatientCity': cleanCity,
      'referredPatientPincode': cleanPincode,
      'referredPatientLocation': cleanLocation,
      'requiredSpecialist': requiredSpecialist.trim(),
      'clinicalComplaint': clinicalComplaint.trim(),
      'sendWhatsApp': whatsappConsent ?? sendWhatsApp,
      'whatsappConsent': whatsappConsent ?? sendWhatsApp,
      if (preferredDate != null && preferredDate.trim().isNotEmpty) 'preferredDate': preferredDate.trim(),
      if (preferredTime != null && preferredTime.trim().isNotEmpty) 'preferredTime': preferredTime.trim(),
      if (consultationMode != null && consultationMode.trim().isNotEmpty) 'consultationMode': consultationMode.trim(),
      if (isFriendReferral) 'isFriendReferral': true,
      if (isFriendReferral) 'source': 'favourite_doctor',
      'autoCreateReferredPatient': autoCreateReferredPatient && !isFriendReferral,
      if (trimmedDoctorId.isNotEmpty) 'doctorId': trimmedDoctorId,
      if (trimmedDoctorId.isNotEmpty) 'doctor_id': trimmedDoctorId,
      if (trimmedClinicId.isNotEmpty) 'clinicId': trimmedClinicId,
      if (trimmedClinicId.isNotEmpty) 'clinic_id': trimmedClinicId,
      'doctorName': cleanDocName,
      if (doctorClinicName != null && doctorClinicName.isNotEmpty) 'doctorClinicName': doctorClinicName,
      if (doctorClinicName != null && doctorClinicName.isNotEmpty) 'clinicName': doctorClinicName,
      if (doctorLocation != null && doctorLocation.isNotEmpty) 'doctorLocation': doctorLocation,
      if (doctorLocation != null && doctorLocation.isNotEmpty) 'clinicAddress': doctorLocation,
      if (doctorCity != null && doctorCity.isNotEmpty) 'doctorCity': doctorCity,
      if (doctorPincode != null && doctorPincode.isNotEmpty) 'doctorPincode': doctorPincode,
      if (doctorPhone != null && doctorPhone.isNotEmpty) 'doctorPhone': doctorPhone,
    };

    if (debugCreateReferralPayloadOverride != null) {
      return debugCreateReferralPayloadOverride!(payload);
    }

    String? expressFailureMessage;

    // 1. Primary Express Backend Call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals'));
      final headers = {
        ..._headers,
        if (currentUserId.isNotEmpty) 'x-user-id': currentUserId,
      };
      final body = jsonEncode(payload);
      final httpClient = debugHttpClient;
      final response = await (httpClient != null
              ? httpClient.post(url, headers: headers, body: body)
              : http.post(url, headers: headers, body: body))
          .timeout(const Duration(seconds: 35));

      Map<String, dynamic> data = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          data = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}

      if (response.statusCode == 201 || response.statusCode == 200) {
        return {
          'success': true,
          'referral': data['referral'],
          'referralId': data['referralId'],
          'whatsappNotification': data['whatsappNotification'],
          'notificationStatus': data['notificationStatus'],
          'message': data['message'],
        };
      } else if (response.statusCode == 409) {
        return {
          'success': false,
          'conflict': data['conflict'] == true,
          'reason': data['reason'],
          'isDuplicate': data['isDuplicate'] == true,
          'unavailable': data['unavailable'] == true,
          'message': data['message'] ?? 'A pending referral already exists or the selected slot is unavailable.',
        };
      } else if (response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403) {
        return {
          'success': false,
          'message': data['message'] ?? 'Could not submit referral.',
        };
      } else {
        expressFailureMessage = data['message']?.toString();
      }
    } catch (e) {
      debugPrint('⚠️ Express create referral notice: $e');
      expressFailureMessage = 'Unable to connect to referral server. Please ensure you are signed in and connected.';
    }

    // Direct Supabase users.insert / referrals.insert / notifications.insert fallback removed:
    // Express POST /referrals enforces duplicate checks, slot locking, and trusted server-side notifications.
    return {
      'success': false,
      'message': expressFailureMessage ?? 'Failed to save referral to server. Please try again.',
    };
  }

  static Future<List<dynamic>> Function({String? userId})?
      debugFetchMyPatientReferralsOverride;

  bool _lastFetchMyPatientReferralsSucceeded = false;
  bool get lastFetchMyPatientReferralsSucceeded =>
      _lastFetchMyPatientReferralsSucceeded;

  /// Patient: Fetch Referrals created by the logged-in patient
  Future<List<dynamic>> fetchMyPatientReferrals({
    String? userId,
    int? page,
    int? limit,
  }) async {
    _lastFetchMyPatientReferralsSucceeded = false;
    final override = debugFetchMyPatientReferralsOverride;
    if (override != null) {
      final res = await override(userId: userId);
      _lastFetchMyPatientReferralsSucceeded = true;
      return res;
    }
    final effectiveUserId = (userId != null && userId.isNotEmpty)
        ? userId
        : (SessionService().currentSession?.userId ?? SupabaseService.safeCurrentUser?.id ?? '');

    // 1. Primary Express Backend Call
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, bool ok})> loadPage(int targetPage) async {
        final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/my-referrals')).replace(queryParameters: {
          if (effectiveUserId.isNotEmpty) 'userId': effectiveUserId,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await http.get(
          url,
          headers: {
            ..._headers,
            if (effectiveUserId.isNotEmpty) 'x-user-id': effectiveUserId,
          },
        ).timeout(const Duration(seconds: 35));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data is Map && data['pagination'] is Map) {
            _recordPagination('patient_referrals', data['pagination']);
          }
          final list = data['referrals'] ?? [];
          if (list is List) {
            final meta = (data is Map && data['pagination'] is Map)
                ? ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map))
                : null;
            return (items: List<dynamic>.from(list), meta: meta, ok: true);
          }
        }
        return (items: <dynamic>[], meta: null, ok: false);
      }

      final first = await loadPage(page ?? 1);
      if (first.ok) {
        _lastFetchMyPatientReferralsSucceeded = true;
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      }
    } catch (e) {
      debugPrint('⚠️ Express fetch my referrals notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback
    final client = SupabaseService.safeClient;
    if (client == null) return [];
    try {
      if (effectiveUserId.isNotEmpty) {
        // Try dedicated referrals table
        try {
          String resolvedUserId = '';
          try {
            final dRow = await client
                .from('dentists')
                .select('user_id')
                .eq('id', effectiveUserId)
                .maybeSingle();
            if (dRow != null && dRow['user_id'] != null) {
              resolvedUserId = dRow['user_id'].toString().trim();
            }
          } catch (_) {}
          final referrerFilter =
              (resolvedUserId.isNotEmpty && resolvedUserId != effectiveUserId)
                  ? 'referrer_patient_id.eq.$effectiveUserId,referrer_id.eq.$effectiveUserId,referrer_patient_id.eq.$resolvedUserId,referrer_id.eq.$resolvedUserId'
                  : 'referrer_patient_id.eq.$effectiveUserId,referrer_id.eq.$effectiveUserId';
          dynamic res;
          try {
            res = await client
                .from('referrals')
                .select('*, doctor:dentists!doctor_id(id, speciality, qualifications, users(name, email, phone), clinics(clinic_name, location))')
                .or(referrerFilter)
                .order('created_at', ascending: false);
          } catch (_) {
            res = await client
                .from('referrals')
                .select('*')
                .or(referrerFilter)
                .order('created_at', ascending: false);
          }
          if (res is List) {
            if (res.isNotEmpty) {
              _lastFetchMyPatientReferralsSucceeded = true;
              return List<dynamic>.from(res);
            }
          }
        } catch (_) {}

        // Fallback: Check patient_problem_requests
        try {
          final pprRes = await client
              .from('patient_problem_requests')
              .select('*')
              .ilike('admin_notes', '%REFERRAL_PAYLOAD:%')
              .order('created_at', ascending: false);

          final results = <dynamic>[];
          for (final row in pprRes) {
            final notes = row['admin_notes']?.toString() ?? '';
            if (notes.contains('REFERRAL_PAYLOAD:')) {
              try {
                final jsonStr = notes.split('REFERRAL_PAYLOAD:').last;
                final map = jsonDecode(jsonStr);
                if (map['referrer_patient_id'] == effectiveUserId || map['referrer_id'] == effectiveUserId || effectiveUserId.isEmpty) {
                  map['id'] = row['id'];
                  results.add(map);
                }
              } catch (_) {}
            }
          }
          if (results.isNotEmpty) {
            _lastFetchMyPatientReferralsSucceeded = true;
            return results;
          }
        } catch (_) {}
      }
    } catch (supaErr) {
      debugPrint('Supabase direct fetch my referrals notice: $supaErr');
    }
    return [];
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? doctorId})? debugFetchDoctorReferralsOverride;

  /// Doctor: Fetch Referrals assigned strictly to the authenticated receiving specialist Doctor
  Future<List<dynamic>> fetchDoctorPatientReferrals({
    String? doctorId,
    String? search,
    String? status,
  }) async {
    final res = await fetchDoctorPatientReferralsWithStatus(
      doctorId: doctorId,
      search: search,
      status: status,
    );
    return res.referrals;
  }

  /// Doctor: Fetch Referrals with completion status so callers distinguish empty result from offline error.
  /// Relies strictly on the authenticated session token/identity on backend — does NOT send arbitrary doctorId overrides for doctors.
  Future<({bool succeeded, List<dynamic> referrals})> fetchDoctorPatientReferralsWithStatus({
    String? doctorId,
    String? search,
    String? status,
    int? page,
    int? limit,
  }) async {
    final override = debugFetchDoctorReferralsOverride;
    if (override != null) {
      final list = await override(doctorId: doctorId);
      return (succeeded: true, referrals: List<dynamic>.from(list));
    }

    final sess = SessionService().currentSession;
    final sessRoleLower = (sess?.role ?? '').trim().toLowerCase();
    final isAdminSession = sessRoleLower == 'admin' || sessRoleLower.contains('admin');
    final authUserId = (sess?.userId ?? '').trim().isNotEmpty
        ? sess!.userId.trim()
        : ((doctorId ?? '').trim().isNotEmpty
            ? doctorId!.trim()
            : (SupabaseService.safeCurrentUser?.id ?? '').trim());
    final effectiveDocId = isAdminSession && (doctorId != null && doctorId.trim().isNotEmpty)
        ? doctorId.trim()
        : ((sess?.metadata['dentistId']?.toString().trim().isNotEmpty == true)
            ? sess!.metadata['dentistId'].toString().trim()
            : authUserId);

    // 1. Primary Express Backend Call (backend derives logged-in doctor strictly from authenticated token/session)
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, int statusCode})> loadPage(int targetPage) async {
        final qp = <String, String>{};
        if (isAdminSession && effectiveDocId.isNotEmpty) {
          qp['doctorId'] = effectiveDocId;
        }
        if (search != null && search.trim().isNotEmpty) {
          qp['search'] = search.trim();
        }
        if (status != null && status.trim().isNotEmpty && status.trim().toLowerCase() != 'all') {
          qp['status'] = status.trim();
        }
        if (targetPage > 1 || page != null) {
          qp['page'] = '$targetPage';
        }
        if (limit != null && limit > 0) {
          qp['limit'] = '$limit';
        }
        final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/doctor')).replace(
          queryParameters: qp.isEmpty ? null : qp,
        );
        final response = await http.get(
          url,
          headers: {
            ..._headersWithUser(authUserId),
            'Cache-Control': 'no-cache',
            'Pragma': 'no-cache',
          },
        ).timeout(const Duration(seconds: 35));

        if (response.statusCode != 200) {
          return (items: <dynamic>[], meta: null, statusCode: response.statusCode);
        }
        final data = jsonDecode(response.body);
        ApiPaginationMeta? meta;
        if (data is Map && data['pagination'] is Map) {
          meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
          _recordPagination('doctor_referrals', data['pagination']);
        }
        final list = data is Map ? (data['referrals'] ?? const []) : const [];
        return (items: list is List ? List<dynamic>.from(list) : <dynamic>[], meta: meta, statusCode: 200);
      }

      final first = await loadPage(page ?? 1);
      if (first.statusCode == 401 || first.statusCode == 403) {
        return (succeeded: true, referrals: const <dynamic>[]);
      }
      if (first.statusCode == 200) {
        final allItems = (page != null && page > 0)
            ? first.items
            : await fetchRemainingPaginatedPages<dynamic>(
                firstPageItems: first.items,
                firstPageMeta: first.meta,
                idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
                fetchPage: (nextPage) async {
                  final r = await loadPage(nextPage);
                  return (items: r.items, meta: r.meta);
                },
              );
        return (succeeded: true, referrals: allItems);
      }
    } catch (e) {
      debugPrint('⚠️ Express fetch doctor referrals notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback (strictly scoped to the authenticated doctor's own dentist.id / user_id ONLY)
    final isDoctorSession = sessRoleLower == 'dentist' || sessRoleLower == 'doctor';
    if (sess == null || (!isDoctorSession && !isAdminSession)) {
      return (succeeded: false, referrals: const <dynamic>[]);
    }
    final client = SupabaseService.safeClient;
    if (client == null) return (succeeded: false, referrals: const <dynamic>[]);
    try {
      if (effectiveDocId.isNotEmpty) {
        // Try dedicated referrals table
        try {
          String? altDocId;
          try {
            final d = await client.from('dentists').select('id, user_id').or('id.eq.$effectiveDocId,user_id.eq.$effectiveDocId').maybeSingle();
            if (d != null) {
              altDocId = d['id']?.toString() == effectiveDocId ? d['user_id']?.toString() : d['id']?.toString();
            }
          } catch (_) {}

          final allowedDocIds = <String>{
            effectiveDocId,
            if (altDocId != null && altDocId.trim().isNotEmpty) altDocId.trim(),
          };
          final conds = ['doctor_id.eq.$effectiveDocId', 'assigned_doctor_id.eq.$effectiveDocId'];
          if (altDocId != null && altDocId.isNotEmpty) {
            conds.add('doctor_id.eq.$altDocId');
            conds.add('assigned_doctor_id.eq.$altDocId');
          }

          dynamic res;
          try {
            res = await client
                .from('referrals')
                .select('*, referrer:users!referrer_patient_id(id, name, email, phone, role)')
                .or(conds.join(','))
                .order('created_at', ascending: false);
          } catch (_) {
            res = await client
                .from('referrals')
                .select('*')
                .or(conds.join(','))
                .order('created_at', ascending: false);
          }
          if (res is List) {
            // Authoritative receiving-doctor post-filter: assigned_doctor_id || doctor_id MUST belong to this doctor
            final strictRows = res.where((row) {
              if (row is! Map) return false;
              final assignedId = (row['assigned_doctor_id'] ?? '').toString().trim();
              final docId = (row['doctor_id'] ?? '').toString().trim();
              final authoritativeReceivingId = assignedId.isNotEmpty ? assignedId : docId;
              return authoritativeReceivingId.isNotEmpty && allowedDocIds.contains(authoritativeReceivingId);
            }).toList();
            return (succeeded: true, referrals: strictRows);
          }
        } catch (_) {}
      }
    } catch (supaErr) {
      debugPrint('Supabase direct fetch doctor referrals notice: $supaErr');
    }
    return (succeeded: false, referrals: const <dynamic>[]);
  }

  /// Fetch an individual referral by ID with backend authorization enforcement.
  Future<Map<String, dynamic>> fetchReferralById(String referralId, {String? scope}) async {
    final cleanId = referralId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'statusCode': 400, 'message': 'Referral ID is required.'};
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$cleanId')).replace(
        queryParameters: (scope != null && scope.trim().isNotEmpty) ? {'scope': scope.trim()} : null,
      );
      final response = await http.get(
        url,
        headers: {
          ..._headersWithUser(),
          'Cache-Control': 'no-cache',
          'Pragma': 'no-cache',
        },
      ).timeout(const Duration(seconds: 35));
      final body = jsonDecode(response.body);
      if (body is Map) {
        return {
          ...Map<String, dynamic>.from(body),
          'statusCode': response.statusCode,
        };
      }
      return {'success': response.statusCode == 200, 'statusCode': response.statusCode};
    } catch (e) {
      return {'success': false, 'offline': true, 'message': e.toString()};
    }
  }

  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function({String search})? debugFetchClinicPatientsOverride;

  @visibleForTesting
  static Future<({List<Map<String, dynamic>> clinics, List<Map<String, dynamic>> doctors, String? error})> Function({
    required String type,
    required String query,
  })? debugSearchClinicReferralDestinationsOverride;

  /// Clinic: Fetch ONLY patients legitimately associated with the authenticated clinic (excludes deleted patients)
  Future<({bool succeeded, List<Map<String, dynamic>> patients, String? error})> fetchClinicPatients({
    String search = '',
  }) async {
    final override = debugFetchClinicPatientsOverride;
    if (override != null) {
      final list = await override(search: search);
      return (succeeded: true, patients: list, error: null);
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/patients')).replace(queryParameters: {
        if (search.trim().isNotEmpty) 'search': search.trim(),
      });
      final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final raw = data['patients'];
        if (raw is List) {
          return (
            succeeded: true,
            patients: raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList(),
            error: null,
          );
        }
      }
      final errData = jsonDecode(response.body);
      return (
        succeeded: false,
        patients: const <Map<String, dynamic>>[],
        error: errData['message']?.toString() ?? 'Failed to load clinic patients.',
      );
    } catch (e) {
      return (
        succeeded: false,
        patients: const <Map<String, dynamic>>[],
        error: 'Unable to load clinic patients right now.',
      );
    }
  }

  /// Clinic: Search-based destination discovery for Option A (Clinics) and Option B (Doctors)
  Future<({List<Map<String, dynamic>> clinics, List<Map<String, dynamic>> doctors, String? error})>
      searchClinicReferralDestinations({
    required String type,
    required String query,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) {
      return (
        clinics: const <Map<String, dynamic>>[],
        doctors: const <Map<String, dynamic>>[],
        error: null,
      );
    }

    final override = debugSearchClinicReferralDestinationsOverride;
    if (override != null) {
      return override(type: type, query: cleanQuery);
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinic/referrals/destinations')).replace(queryParameters: {
        'type': type.trim().isNotEmpty ? type.trim() : 'all',
        'q': cleanQuery,
      });
      final response = await http.get(url, headers: _headersWithUser()).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final clinicsRaw = data['clinics'] is List ? data['clinics'] as List : const [];
        final doctorsRaw = data['doctors'] is List ? data['doctors'] as List : const [];
        return (
          clinics: clinicsRaw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList(),
          doctors: doctorsRaw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList(),
          error: null,
        );
      }
      final errData = jsonDecode(response.body);
      return (
        clinics: const <Map<String, dynamic>>[],
        doctors: const <Map<String, dynamic>>[],
        error: errData['message']?.toString() ?? 'Search failed.',
      );
    } catch (e) {
      return (
        clinics: const <Map<String, dynamic>>[],
        doctors: const <Map<String, dynamic>>[],
        error: 'Unable to search referral destinations right now.',
      );
    }
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? clinicId, String? clinicName})? debugFetchClinicReferralsOverride;

  /// Clinic: Fetch Referrals routed to doctors of this clinic
  Future<List<dynamic>> fetchClinicPatientReferrals({
    String? clinicId,
    String? clinicName,
    int? page,
    int? limit,
  }) async {
    final override = debugFetchClinicReferralsOverride;
    if (override != null) {
      return override(clinicId: clinicId, clinicName: clinicName);
    }

    final effectiveId = (clinicId != null && clinicId.trim().isNotEmpty)
        ? clinicId.trim()
        : (SessionService().currentSession?.userId ?? SupabaseService.safeCurrentUser?.id ?? '');
    final cleanName = (clinicName ?? '').trim();
    if (effectiveId.isEmpty && cleanName.isEmpty) return [];

    // 1. Primary Express Backend Call
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, bool ok})> loadPage(int targetPage) async {
        final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/clinic')).replace(queryParameters: {
          if (effectiveId.isNotEmpty) 'clinicId': effectiveId,
          if (cleanName.isNotEmpty) 'clinicName': cleanName,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await http.get(
          url,
          headers: {
            ..._headers,
            if (effectiveId.isNotEmpty) 'x-user-id': effectiveId,
          },
        ).timeout(const Duration(seconds: 35));

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data is Map && data['referrals'] is List) {
            ApiPaginationMeta? meta;
            if (data['pagination'] is Map) {
              meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
              _recordPagination('clinic_referrals', data['pagination']);
            }
            return (items: List<dynamic>.from(data['referrals'] as List), meta: meta, ok: true);
          }
        }
        return (items: <dynamic>[], meta: null, ok: false);
      }

      final first = await loadPage(page ?? 1);
      if (first.ok) {
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      }
    } catch (e) {
      debugPrint('⚠️ Express fetch clinic referrals notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback (resolve clinic -> dentists + clinic_doctors -> referrals)
    final client = SupabaseService.safeClient;
    if (client == null) return [];
    try {
      String? resolvedClinicId;
      String? resolvedClinicUserId;
      if (effectiveId.isNotEmpty) {
        final cRow = await client
            .from('clinics')
            .select('id, user_id')
            .or('id.eq.$effectiveId,user_id.eq.$effectiveId')
            .limit(1)
            .maybeSingle();
        resolvedClinicId = cRow?['id']?.toString();
        resolvedClinicUserId = cRow?['user_id']?.toString();
      }
      if (resolvedClinicId == null && cleanName.isNotEmpty) {
        final cByName = await client
            .from('clinics')
            .select('id, user_id')
            .ilike('clinic_name', cleanName)
            .limit(1)
            .maybeSingle();
        resolvedClinicId = cByName?['id']?.toString();
        resolvedClinicUserId = cByName?['user_id']?.toString();
      }
      if (resolvedClinicId == null) return [];

      final docIdSet = <String>{};
      final docsRes = await client.from('dentists').select('id').eq('clinic_id', resolvedClinicId);
      for (final row in docsRes) {
        if (row['id'] != null) docIdSet.add(row['id'].toString());
      }
      try {
        final cdRes = await client
            .from('clinic_doctors')
            .select('doctor_id, status')
            .eq('clinic_id', resolvedClinicId);
        for (final row in cdRes) {
          final st = (row['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
          if (st != 'REMOVED' && row['doctor_id'] != null) {
            docIdSet.add(row['doctor_id'].toString());
          }
        }
      } catch (_) {}

      final conds = <String>[
        for (final id in docIdSet) ...['doctor_id.eq.$id', 'assigned_doctor_id.eq.$id'],
        'referrer_patient_id.eq.$resolvedClinicId',
        'referrer_id.eq.$resolvedClinicId',
        if (resolvedClinicUserId != null && resolvedClinicUserId.isNotEmpty) ...[
          'referrer_patient_id.eq.$resolvedClinicUserId',
          'referrer_id.eq.$resolvedClinicUserId',
        ],
      ];
      if (conds.isEmpty) return [];

      final res = await client.from('referrals').select('*').or(conds.join(',')).order('created_at', ascending: false);
      return List<dynamic>.from(res);
    } catch (e) {
      debugPrint('⚠️ Supabase fetch clinic referrals notice: $e');
    }
    return [];
  }

  @visibleForTesting
  static Future<List<dynamic>> Function({String? patientId, String? patientPhone})?
      debugFetchReceivedPatientReferralsOverride;

  /// Patient: Fetch Referrals where this patient is the referred person
  Future<List<dynamic>> fetchReceivedPatientReferrals({
    String? patientId,
    String? patientPhone,
    int? page,
    int? limit,
  }) async {
    final override = debugFetchReceivedPatientReferralsOverride;
    if (override != null) {
      return override(patientId: patientId, patientPhone: patientPhone);
    }
    final effectiveId = (patientId != null && patientId.isNotEmpty)
        ? patientId
        : (SessionService().currentSession?.userId ?? SupabaseService.safeCurrentUser?.id ?? '');
    final effectivePhone = (patientPhone != null && patientPhone.isNotEmpty)
        ? patientPhone
        : (SessionService().currentSession?.phone ?? '');

    // 1. Primary Express Backend Call
    try {
      Future<({List<dynamic> items, ApiPaginationMeta? meta, bool ok})> loadPage(int targetPage) async {
        final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/for-me')).replace(queryParameters: {
          if (effectiveId.isNotEmpty) 'userId': effectiveId,
          if (effectivePhone.isNotEmpty) 'phone': effectivePhone,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });
        final response = await http.get(
          url,
          headers: {
            ..._headers,
            if (effectiveId.isNotEmpty) 'x-user-id': effectiveId,
          },
        ).timeout(const Duration(seconds: 35));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final list = data['referrals'] ?? [];
          if (list is List) {
            ApiPaginationMeta? meta;
            if (data is Map && data['pagination'] is Map) {
              meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
              _recordPagination('received_referrals', data['pagination']);
            }
            return (items: List<dynamic>.from(list), meta: meta, ok: true);
          }
        }
        return (items: <dynamic>[], meta: null, ok: false);
      }

      final first = await loadPage(page ?? 1);
      if (first.ok) {
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<dynamic>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (r) => r is Map ? (r['id'] ?? r['referralCode'] ?? '').toString() : '',
          fetchPage: (nextPage) async {
            final r = await loadPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      }
    } catch (e) {
      debugPrint('⚠️ Express fetch received referrals notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback
    final client = SupabaseService.safeClient;
    if (client == null) return [];
    try {
      final conds = <String>[];
      if (effectiveId.isNotEmpty) {
        conds.add('referred_patient_id.eq.$effectiveId');
        conds.add('referred_user_id.eq.$effectiveId');
      }
      if (effectivePhone.isNotEmpty) {
        final clean = effectivePhone.replaceAll(RegExp(r'[^0-9]'), '');
        final last10 = clean.length >= 10 ? clean.substring(clean.length - 10) : clean;
        if (last10.isNotEmpty) {
          conds.add('referred_patient_mobile.ilike.%$last10%');
        }
      }

      if (conds.isNotEmpty) {
        try {
          dynamic res;
          try {
            res = await client
                .from('referrals')
                .select('*, doctor:dentists!doctor_id(id, speciality, qualifications, users(name, email, phone), clinics(clinic_name, location)), referrer:users!referrer_patient_id(id, name, phone)')
                .or(conds.join(','))
                .order('created_at', ascending: false);
          } catch (_) {
            res = await client
                .from('referrals')
                .select('*')
                .or(conds.join(','))
                .order('created_at', ascending: false);
          }
          if (res is List && res.isNotEmpty) return List<dynamic>.from(res);
        } catch (_) {}
      }
    } catch (supaErr) {
      debugPrint('Supabase direct fetch received referrals notice: $supaErr');
    }
    return [];
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String referralId, {String? confirmedTimeSlot})?
      debugAcceptPatientReferralOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String referralId, {String? rejectionReason})?
      debugRejectPatientReferralOverride;

  /// Doctor: Accept a patient referral (Authoritative Express endpoint; direct client writes revoked under Migration 09)
  Future<Map<String, dynamic>> acceptPatientReferral(
    String referralId, {
    String? confirmedDate,
    String? confirmedTimeSlot,
    String? consultationMode,
  }) async {
    final override = debugAcceptPatientReferralOverride;
    if (override != null) {
      return override(referralId, confirmedTimeSlot: confirmedTimeSlot);
    }

    final sessionRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessionRole == 'patient') {
      return {
        'success': false,
        'statusCode': 403,
        'message': 'Patients cannot accept or reject referrals.'
      };
    }

    // 1. Authoritative Express Backend Call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$referralId/accept'));
      final response = await _httpPatch(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({
          if (confirmedDate != null && confirmedDate.trim().isNotEmpty) 'confirmedDate': confirmedDate.trim(),
          if (confirmedTimeSlot != null && confirmedTimeSlot.trim().isNotEmpty) 'confirmedTimeSlot': confirmedTimeSlot.trim(),
          if (consultationMode != null && consultationMode.trim().isNotEmpty) 'consultationMode': consultationMode.trim(),
        }),
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
      try {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic>) {
          return {'success': false, 'statusCode': response.statusCode, ...body};
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'conflict': response.statusCode == 409,
        'message': response.statusCode == 409
            ? 'The preferred time slot is no longer available. Please choose another slot.'
            : 'Failed to accept referral.',
      };
    } catch (e) {
      debugPrint('⚠️ Express accept referral notice: $e');
      return {'success': false, 'message': 'Unable to accept referral right now. Server unreachable.'};
    }
  }

  /// Doctor: Reject a patient referral (Authoritative Express endpoint; direct client writes revoked under Migration 09)
  Future<Map<String, dynamic>> rejectPatientReferral(String referralId, {String? rejectionReason}) async {
    final override = debugRejectPatientReferralOverride;
    if (override != null) {
      return override(referralId, rejectionReason: rejectionReason);
    }
    final reason = rejectionReason ?? 'Doctor is currently unavailable';

    final sessionRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessionRole == 'patient') {
      return {
        'success': false,
        'statusCode': 403,
        'message': 'Patients cannot accept or reject referrals.'
      };
    }

    // 1. Authoritative Express Backend Call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$referralId/reject'));
      final response = await _httpPatch(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({'rejectionReason': reason}),
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
      try {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic>) {
          return {'success': false, 'statusCode': response.statusCode, ...body};
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Failed to decline referral.',
      };
    } catch (e) {
      debugPrint('⚠️ Express reject referral notice: $e');
      return {'success': false, 'message': 'Unable to reject referral right now. Server unreachable.'};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String referralId, {required String status, String? reason})?
      debugUpdatePatientReferralStatusOverride;

  /// Update patient referral status across all 5 states (Pending, Accepted, Rejected, Contacted, Completed)
  Future<Map<String, dynamic>> updatePatientReferralStatus(
    String referralId, {
    required String status,
    String? reason,
  }) async {
    final override = debugUpdatePatientReferralStatusOverride;
    if (override != null) {
      return override(referralId, status: status, reason: reason);
    }

    final sessionRole = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessionRole == 'patient') {
      return {
        'success': false,
        'statusCode': 403,
        'message': 'Patients cannot update referral status.'
      };
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$referralId/status'));
      final response = await _httpPatch(
        url,
        headers: _headersWithUser(),
        body: jsonEncode({
          'status': status,
          if (reason != null && reason.trim().isNotEmpty) 'rejectionReason': reason.trim(),
        }),
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
      try {
        final body = jsonDecode(response.body);
        if (body is Map<String, dynamic>) {
          return {'success': false, 'statusCode': response.statusCode, ...body};
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Unable to update referral status.',
      };
    } catch (e) {
      debugPrint('⚠️ Express update referral status notice: $e');
      return {'success': false, 'message': 'Unable to update referral status right now. Server unreachable.'};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String referralId)?
      debugDeletePatientReferralOverride;

  /// Delete a patient referral permanently from backend & Supabase
  Future<Map<String, dynamic>> deletePatientReferral(String referralId) async {
    final override = debugDeletePatientReferralOverride;
    if (override != null) {
      return override(referralId);
    }
    // 1. Primary Express Backend Call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$referralId'));
      final client = debugHttpClient;
      final response = await (client != null
              ? client.delete(url, headers: _headersWithUser())
              : http.delete(url, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 204) {
        if (response.body.trim().isEmpty) return {'success': true, 'deleted': true};
        return jsonDecode(response.body);
      }
      Map<String, dynamic> body = <String, dynamic>{};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        ...body,
        if (body['message'] == null)
          'message': (response.statusCode == 401 || response.statusCode == 403 || response.statusCode == 404)
              ? 'Unauthorized to delete this referral.'
              : 'Unable to delete referral right now. Please try again.',
      };
    } catch (e) {
      debugPrint('⚠️ Express delete referral notice: $e');
      // Direct Supabase fallback & false-success return removed:
      // Express DELETE /referrals/:id enforces ownership and cascade integrity.
      return {
        'success': false,
        'message': 'Unable to delete referral right now. Server unreachable.',
      };
    }
  }

  /// Check whether patient mobile already exists in DentaGuru
  Future<Map<String, dynamic>> checkPatientExistsByMobile(String mobile) async {
    final cleanDigits = mobile.replaceAll(RegExp(r'[^0-9]'), '');
    final last10 = cleanDigits.length >= 10 ? cleanDigits.substring(cleanDigits.length - 10) : cleanDigits;

    // 1. Express Backend Call
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/check-patient'));
      final response = await http.post(
        url,
        headers: _headers,
        body: jsonEncode({'phone': last10}),
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
    } catch (_) {}

    // 2. Direct Supabase Fallback
    final client = SupabaseService.safeClient;
    if (client == null) {
      return {'success': true, 'exists': false};
    }
    try {
      final u = await client
          .from('users')
          .select('id, name, phone, email, city, pincode')
          .eq('phone', last10)
          .maybeSingle();

      if (u != null) {
        return {'success': true, 'exists': true, 'patient': u};
      }
      return {'success': true, 'exists': false};
    } catch (_) {
      return {'success': true, 'exists': false};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? debugGetWhatsAppConfigStatusOverride;

  /// Fetches credential-free WhatsApp Business API readiness from backend.
  Future<Map<String, dynamic>> getWhatsAppConfigStatus() async {
    final override = debugGetWhatsAppConfigStatusOverride;
    if (override != null) {
      return override();
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/whatsapp-config-status'));
      final response = await http
          .get(url, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final raw = jsonDecode(response.body);
        if (raw is Map) return Map<String, dynamic>.from(raw);
      }
      return {'success': false, 'configured': false, 'readyForDirectSend': false};
    } catch (e) {
      return {'success': false, 'configured': false, 'readyForDirectSend': false, 'error': e.toString()};
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(
    String referralId, {
    String? messageType,
    String? customMessage,
    bool whatsappConsent,
    String? deliveryMode,
  })? debugSendReferralWhatsAppOverride;

  /// Send accepted-referral WhatsApp confirmation via secure backend WhatsApp Business API
  /// (or record manual fallback open with `deliveryMode: 'manual_fallback'`).
  Future<Map<String, dynamic>> sendReferralWhatsAppNotification(
    String referralId, {
    String messageType = 'accepted',
    String? customMessage,
    bool whatsappConsent = true,
    String? deliveryMode,
  }) async {
    final override = debugSendReferralWhatsAppOverride;
    if (override != null) {
      return override(
        referralId,
        messageType: messageType,
        customMessage: customMessage,
        whatsappConsent: whatsappConsent,
        deliveryMode: deliveryMode,
      );
    }

    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/referrals/$referralId/notify-whatsapp'));
      final response = await http
          .post(
            url,
            headers: _headersWithUser(),
            body: jsonEncode({
              'messageType': messageType,
              'whatsappConsent': whatsappConsent,
              if (deliveryMode != null && deliveryMode.trim().isNotEmpty)
                'deliveryMode': deliveryMode.trim(),
              if (customMessage != null && customMessage.trim().isNotEmpty)
                'customMessage': customMessage.trim(),
            }),
          )
          .timeout(const Duration(seconds: 35));

      Map<String, dynamic> decoded = {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) decoded = Map<String, dynamic>.from(raw);
      } catch (_) {}

      if (response.statusCode == 200) {
        return {
          'success': decoded['success'] == true,
          'deduplicated': decoded['deduplicated'] == true,
          'alreadySent': decoded['alreadySent'] == true,
          'manualFallback': decoded['manualFallback'] == true,
          'deliveryMethod': decoded['deliveryMethod'],
          'waMeUrl': decoded['waMeUrl'],
          'configHealth': decoded['configHealth'],
          'message': decoded['message'],
          'whatsappNotification': decoded['whatsappNotification'],
          'referral': decoded['referral'],
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'code': decoded['code'],
        'whatsappStatus': decoded['whatsappStatus'] ?? 'Failed',
        'message': decoded['message'] ?? 'Could not send WhatsApp notification.',
      };
    } catch (e) {
      return {
        'success': false,
        'whatsappStatus': 'Failed',
        'message': 'Network error while dispatching WhatsApp notification: $e',
      };
    }
  }

  /// Trigger or retry WhatsApp Notification
  Future<bool> triggerWhatsAppNotification(String referralId) async {
    final res = await sendReferralWhatsAppNotification(referralId, messageType: '');
    return res['success'] == true;
  }

  /// Test-only hook so widget tests can supply notification rows without a backend.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> Function({String? role, String? userId})? debugFetchNotificationsOverride;
  bool lastFetchNotificationsSucceeded = false;

  /// Fetch in-app notifications from Express backend first (with RBAC, token refresh retry & Doctor ID resolution),
  /// with Direct 24/7 Supabase Cloud Fallback when an authenticated Supabase session is present.
  Future<List<Map<String, dynamic>>> fetchNotifications({
    String? role,
    String? userId,
    int? page,
    int? limit,
  }) async {
    final override = debugFetchNotificationsOverride;
    if (override != null) {
      lastFetchNotificationsSucceeded = true;
      return override(role: role, userId: userId);
    }

    lastFetchNotificationsSucceeded = false;
    final sessionUserId = (SessionService().currentSession?.userId ?? '').trim();
    final effectiveUserId = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : (sessionUserId.isNotEmpty ? sessionUserId : (SupabaseService.safeCurrentUser?.id ?? ''));
    final roleLower = (role ?? '').trim().toLowerCase();
    final isAdminQuery = roleLower == 'admin' ||
        roleLower == 'sub-admin' ||
        roleLower == 'subadmin' ||
        roleLower == 'sub_admin' ||
        roleLower == 'coordinator' ||
        roleLower == 'district_coordinator';
    // Unregistered / unauthenticated non-admin users must never fetch notifications
    if (!isAdminQuery && (effectiveUserId.isEmpty || effectiveUserId.toUpperCase() == 'ALL')) {
      return [];
    }

    // 1. Primary Express Backend Call (with automatic 401/403 expired-token refresh & single retry)
    try {
      Future<({List<Map<String, dynamic>> items, ApiPaginationMeta? meta, bool ok})> loadNotifPage(int targetPage) async {
        final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/notifications')).replace(queryParameters: {
          if (role != null && role.isNotEmpty) 'role': role,
          if (effectiveUserId.isNotEmpty) 'userId': effectiveUserId,
          if (targetPage > 1 || page != null) 'page': '$targetPage',
          if (limit != null && limit > 0) 'limit': '$limit',
        });

        Future<http.Response> sendGet() => _httpGet(
              url,
              headers: {
                ..._headers,
                if (effectiveUserId.isNotEmpty) 'x-user-id': effectiveUserId,
              },
            ).timeout(const Duration(seconds: 35));

        final sentToken = (currentToken ?? '').trim();
        var response = await sendGet();

        if (response.statusCode == 401 || response.statusCode == 403) {
          Map<String, dynamic>? errBody;
          try {
            final decoded = jsonDecode(response.body);
            if (decoded is Map) errBody = Map<String, dynamic>.from(decoded);
          } catch (_) {}
          _handlePossibleSessionRevocation(response.statusCode, errBody);
          final errCode = (errBody?['code'] ?? '').toString().trim().toUpperCase();
          final errMsg = (errBody?['message'] ?? '').toString().trim().toLowerCase();
          final isRevoked = response.statusCode == 401 &&
              (errCode == 'SESSION_REVOKED' || errCode == 'SESSION_EXPIRED');
          final bool isTokenAuthErr = response.statusCode == 401 ||
              errCode == 'TOKEN_EXPIRED' ||
              errCode == 'INVALID_TOKEN' ||
              errMsg.contains('invalid or expired token') ||
              errMsg.contains('token expired') ||
              errMsg.contains('jwt expired') ||
              errMsg.contains('invalid signature');

          if (!isRevoked && isTokenAuthErr && SessionService().currentSession != null) {
            final latestToken = (SessionService().currentSession?.token ?? currentToken ?? '').trim();
            if (latestToken.isNotEmpty && sentToken.isNotEmpty && latestToken != sentToken) {
              setAuthToken(latestToken);
              response = await sendGet();
            } else {
              final refreshed = await SessionService().refreshAccessTokenIfNeeded(force: true);
              if (refreshed != null &&
                  refreshed.token.trim().isNotEmpty &&
                  SessionService().lastRefreshOutcome == AuthRefreshOutcome.succeeded) {
                setAuthToken(refreshed.token);
                response = await sendGet();
              }
            }
          }
        }

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          final list = data['notifications'] ?? data['data'] ?? [];
          if (list is List) {
            ApiPaginationMeta? meta;
            if (data is Map && data['pagination'] is Map) {
              meta = ApiPaginationMeta.fromJson(Map<String, dynamic>.from(data['pagination'] as Map));
              _recordPagination('notifications', data['pagination']);
            }
            return (
              items: list.map((e) => Map<String, dynamic>.from(e)).toList(),
              meta: meta,
              ok: true,
            );
          }
        }
        return (items: <Map<String, dynamic>>[], meta: null, ok: false);
      }

      final first = await loadNotifPage(page ?? 1);
      if (first.ok) {
        lastFetchNotificationsSucceeded = true;
        if (page != null && page > 0) return first.items;
        return await fetchRemainingPaginatedPages<Map<String, dynamic>>(
          firstPageItems: first.items,
          firstPageMeta: first.meta,
          idOf: (n) => (n['id'] ?? '').toString(),
          fetchPage: (nextPage) async {
            final r = await loadNotifPage(nextPage);
            return (items: r.items, meta: r.meta);
          },
        );
      }
    } catch (e) {
      debugPrint('Express fetch notifications notice: $e');
    }

    // 2. Direct Supabase Cloud Fallback (strictly scoped by authenticated recipient_id for non-admins)
    final client = SupabaseService.safeClient;
    if (client == null || client.auth.currentSession == null) {
      return [];
    }
    try {
      var query = client.from('notifications').select(
            'id, recipient_role, recipient_id, title, message, type, is_read, read, referral_id, appointment_id, request_id, district_id, district, data, created_at',
          );
      if (isAdminQuery) {
        final conds = <String>[
          'recipient_role.eq.Admin',
          'recipient_role.eq.Sub-Admin',
          'recipient_role.eq.Coordinator',
          'recipient_id.eq.ALL_ADMINS',
          if (effectiveUserId.isNotEmpty) 'recipient_id.eq.$effectiveUserId',
        ];
        query = query.or(conds.join(','));
      } else {
        query = query.eq('recipient_id', effectiveUserId);
      }
      final res = await query.order('created_at', ascending: false).limit(100);
      lastFetchNotificationsSucceeded = true;
      if (res.isNotEmpty) {
        return List<Map<String, dynamic>>.from(res);
      }
    } catch (e) {
      debugPrint('⚠️ Supabase fetch notifications notice: $e');
    }
    return [];
  }

  @visibleForTesting
  static Future<bool> Function(String notifId)? debugMarkNotificationAsReadOverride;

  @visibleForTesting
  static Future<bool> Function({String? role, String? userId})?
      debugMarkAllNotificationsAsReadOverride;

  Future<http.Response> _retryPutWithTokenRefresh(
    Future<http.Response> Function() sendPut,
  ) async {
    final sentToken = (currentToken ?? '').trim();
    var response = await sendPut();
    if (response.statusCode == 401 || response.statusCode == 403) {
      Map<String, dynamic>? errBody;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) errBody = Map<String, dynamic>.from(decoded);
      } catch (_) {}
      _handlePossibleSessionRevocation(response.statusCode, errBody);
      final errCode = (errBody?['code'] ?? '').toString().trim().toUpperCase();
      final errMsg = (errBody?['message'] ?? '').toString().trim().toLowerCase();
      final isRevoked = response.statusCode == 401 &&
          (errCode == 'SESSION_REVOKED' || errCode == 'SESSION_EXPIRED');
      final bool isTokenAuthErr = response.statusCode == 401 ||
          errCode == 'TOKEN_EXPIRED' ||
          errCode == 'INVALID_TOKEN' ||
          errMsg.contains('invalid or expired token') ||
          errMsg.contains('token expired') ||
          errMsg.contains('jwt expired') ||
          errMsg.contains('invalid signature');

      if (!isRevoked && isTokenAuthErr && SessionService().currentSession != null) {
        final latestToken =
            (SessionService().currentSession?.token ?? currentToken ?? '').trim();
        if (latestToken.isNotEmpty && sentToken.isNotEmpty && latestToken != sentToken) {
          setAuthToken(latestToken);
          response = await sendPut();
        } else {
          final refreshed =
              await SessionService().refreshAccessTokenIfNeeded(force: true);
          if (refreshed != null &&
              refreshed.token.trim().isNotEmpty &&
              SessionService().lastRefreshOutcome == AuthRefreshOutcome.succeeded) {
            setAuthToken(refreshed.token);
            response = await sendPut();
          }
        }
      }
    }
    return response;
  }

  /// Mark notification as read via authoritative Express/Edge backend (direct client updates revoked under Migration 09)
  Future<bool> markNotificationAsRead(String notifId) async {
    final cleanId = notifId.trim();
    if (cleanId.isEmpty) return false;
    if (debugMarkNotificationAsReadOverride != null) {
      return debugMarkNotificationAsReadOverride!(cleanId);
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
          Uri.parse('${ApiConstants.baseUrl}/notifications/$cleanId/read'));
      final res = await _retryPutWithTokenRefresh(
        () => _httpPut(url, headers: _headers)
            .timeout(const Duration(seconds: 35)),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map && decoded['success'] == false) return false;
        } catch (_) {}
        return true;
      }
      debugPrint(
          '⚠️ markNotificationAsRead failed ($cleanId): HTTP ${res.statusCode}');
      return false;
    } catch (e) {
      debugPrint('⚠️ Express markNotificationAsRead notice: $e');
      return false;
    }
  }

  /// Mark all notifications as read for a given role & userId
  Future<bool> markAllNotificationsAsRead({String? role, String? userId}) async {
    if (debugMarkAllNotificationsAsReadOverride != null) {
      return debugMarkAllNotificationsAsReadOverride!(
        role: role,
        userId: userId,
      );
    }
    final sessionUserId = (SessionService().currentSession?.userId ?? '').trim();
    final effectiveUserId = (userId != null && userId.trim().isNotEmpty)
        ? userId.trim()
        : (sessionUserId.isNotEmpty
            ? sessionUserId
            : (SupabaseService.safeCurrentUser?.id ?? ''));
    final roleLower = (role ?? '').trim().toLowerCase();
    final isAdminQuery = roleLower == 'admin' ||
        roleLower == 'sub-admin' ||
        roleLower == 'subadmin' ||
        roleLower == 'sub_admin' ||
        roleLower == 'coordinator' ||
        roleLower == 'district_coordinator';
    // Unregistered / unauthenticated non-admin users must never mark notifications read
    if (!isAdminQuery &&
        (effectiveUserId.isEmpty || effectiveUserId.toUpperCase() == 'ALL')) {
      return false;
    }
    try {
      final url = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
          Uri.parse('${ApiConstants.baseUrl}/notifications/read-all'));
      final res = await _retryPutWithTokenRefresh(
        () => _httpPut(
          url,
          headers: _headers,
          body: jsonEncode({
            if (role != null && role.isNotEmpty) 'role': role,
            if (effectiveUserId.isNotEmpty) 'userId': effectiveUserId,
          }),
        ).timeout(const Duration(seconds: 35)),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        try {
          final decoded = jsonDecode(res.body);
          if (decoded is Map && decoded['success'] == false) return false;
        } catch (_) {}
        return true;
      }
      debugPrint('⚠️ markAllNotificationsAsRead failed: HTTP ${res.statusCode}');
      return false;
    } catch (e) {
      debugPrint('⚠️ Express markAllNotificationsAsRead notice: $e');
      return false;
    }
  }

  /// Direct client notification INSERT is intentionally disabled (RLS-enforced server-side only).
  Future<bool> createInAppNotification({
    required String recipientRole,
    required String recipientId,
    required String title,
    required String message,
    String type = 'GENERAL',
  }) async {
    debugPrint('Blocked direct client notification insert ($type); notifications must be created by trusted Express endpoints.');
    return false;
  }

  // ─────────────────────────────────────────────
  // DOCTOR AVAILABILITY & TIME SLOT MANAGEMENT
  // ─────────────────────────────────────────────

  Future<Map<String, String?>> _resolveCanonicalDoctorIdsSupabase(SupabaseClient client, String dentistId) async {
    String canonicalDentistId = dentistId;
    String? userId;
    try {
      final dRow = await client
          .from('dentists')
          .select('id, user_id')
          .or('id.eq.$dentistId,user_id.eq.$dentistId')
          .limit(1)
          .maybeSingle();
      if (dRow != null) {
        if (dRow['id'] != null) canonicalDentistId = dRow['id'].toString();
        if (dRow['user_id'] != null) userId = dRow['user_id'].toString();
      }
    } catch (_) {}
    return {'dentistId': canonicalDentistId, 'userId': userId};
  }

  /// Fetch Doctor Availability (Express API with 35s timeout & Direct Supabase Fallback)
  Future<Map<String, dynamic>> fetchDoctorAvailability({
    required String dentistId,
    String? date,
    String? consultationType,
  }) async {
    // 1. Primary Express Backend Call
    try {
      final queryParams = {
        'dentistId': dentistId,
        if (date != null && date.isNotEmpty) 'date': date.contains('T') ? date.split('T').first : date,
        if (consultationType != null && consultationType.trim().isNotEmpty)
          'consultationType': consultationType.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability')).replace(queryParameters: queryParams);
      final httpClient = debugHttpClient;
      final response = await (httpClient != null
              ? httpClient.get(uri, headers: _headers)
              : http.get(uri, headers: _headers))
          .timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['bookingRules'] is Map) {
          BookingRulesConfig.applyFromJson(Map<String, dynamic>.from(data['bookingRules'] as Map));
        }
        return {
          'success': true,
          'availability': data['availability'],
          'availabilities': data['availabilities'],
          'schedule': data['schedule'],
          'blockedDates': data['blockedDates'],
          'bookingRules': data['bookingRules'],
        };
      }
    } catch (e) {
      debugPrint('Express fetchDoctorAvailability notice: $e');
    }

    // 2. Direct 24/7 Supabase Cloud Fallback
    try {
      final client = Supabase.instance.client;
      final cleanDate = (date != null && date.isNotEmpty)
          ? (date.contains('T') ? date.split('T').first : date)
          : null;

      final resolved = await _resolveCanonicalDoctorIdsSupabase(client, dentistId);
      final canonicalId = resolved['dentistId'] ?? dentistId;
      final userId = resolved['userId'];
      final idsToMatch = <String>{dentistId, canonicalId, if (userId != null) userId};
      final idFilter = idsToMatch.map((id) => 'dentist_id.eq.$id').join(',');

      Map<String, dynamic>? scheduleMap;
      try {
        final schedRow = await client
            .from('doctor_scheduling_settings')
            .select('*')
            .or(idFilter)
            .limit(1)
            .maybeSingle();
        if (schedRow != null) {
          scheduleMap = Map<String, dynamic>.from(schedRow);
        }
      } catch (_) {}

      if (cleanDate != null) {
        final record = await client
            .from('doctor_availability')
            .select('*')
            .or(idFilter)
            .eq('date', cleanDate)
            .limit(1)
            .maybeSingle();

        // Cross-reference appointments for booked slots
        final appts = await client
            .from('appointments')
            .select('date, appointment_date, time_slot, status')
            .or(idFilter)
            .catchError((_) => []);

        final bookedSlots = <String>[];
        for (final a in (appts as List)) {
          final status = (a['status'] ?? '').toString().toUpperCase();
          if (status == 'CANCELLED' || status == 'REJECTED') continue;
          final aDate = (a['appointment_date'] ?? a['date'] ?? '').toString().split('T').first;
          if (aDate == cleanDate) {
            final slot = (a['time_slot'] ?? '').toString().trim();
            if (slot.isNotEmpty) bookedSlots.add(slot);
          }
        }

        final isBlocked = record != null && (record['is_blocked'] == true);
        final blockedReason = record?['blocked_reason']?.toString();
        final rawSlots = record?['slots'];
        final List<String> allSlots = rawSlots is List
            ? rawSlots.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList()
            : [];

        final availableSlots = isBlocked
            ? <String>[]
            : allSlots.where((s) => !bookedSlots.any((b) => b.toLowerCase() == s.toLowerCase())).toList();

        return {
          'success': true,
          'hasCustomRecord': record != null,
          'schedule': scheduleMap,
          'availability': {
            'dentistId': canonicalId,
            'date': cleanDate,
            'dayOfWeek': record?['day_of_week'] ?? '',
            'startTime': record?['start_time'] ?? scheduleMap?['startTime'] ?? '09:00 AM',
            'endTime': record?['end_time'] ?? scheduleMap?['endTime'] ?? '05:00 PM',
            'slotDurationMinutes': record?['slot_duration_minutes'] ?? scheduleMap?['slotDurationMinutes'] ?? 30,
            'hasBreak': scheduleMap?['hasBreak'] ?? true,
            'breakStartTime': scheduleMap?['breakStartTime'],
            'breakEndTime': scheduleMap?['breakEndTime'],
            'workingDays': scheduleMap?['workingDays'],
            'allSlots': allSlots,
            'bookedSlots': bookedSlots,
            'availableSlots': availableSlots,
            'isBlocked': isBlocked,
            'blockedReason': blockedReason,
          }
        };
      } else {
        final records = await client
            .from('doctor_availability')
            .select('*')
            .or(idFilter)
            .order('date', ascending: true);
        final blocked = (records as List).where((r) => r['is_blocked'] == true).toList();
        return {
          'success': true,
          'availabilities': records,
          'blockedDates': blocked,
          'schedule': scheduleMap,
        };
      }
    } catch (e) {
      debugPrint('Supabase direct fetchDoctorAvailability notice: $e');
      return {'success': false, 'message': 'Failed to fetch doctor availability: $e'};
    }
  }

  /// Fetch Persisted Weekly Schedule & Blocked Dates
  Future<Map<String, dynamic>> fetchDoctorSchedule({required String dentistId}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/schedule'))
          .replace(queryParameters: {'dentistId': dentistId});
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('doctor_schedule', decoded['pagination']);
        }
        return decoded;
      }
    } catch (e) {
      debugPrint('Express fetchDoctorSchedule notice: $e');
    }
    return await fetchDoctorAvailability(dentistId: dentistId);
  }

  /// Update Persisted Weekly & Smart Schedule (Working Days, Hours, Multiple Breaks, Online/In-Person Schedules, Durations, Buffers, Daily Limits)
  Future<Map<String, dynamic>> updateDoctorSchedule({
    required String dentistId,
    required List<String> workingDays,
    required String startTime,
    required String endTime,
    required int slotDurationMinutes,
    required bool hasBreak,
    String? breakStartTime,
    String? breakEndTime,
    List<Map<String, String>>? breaks,
    bool? inPersonEnabled,
    int? inPersonDurationMinutes,
    bool? onlineEnabled,
    int? onlineDurationMinutes,
    bool? useSeparateOnlineHours,
    List<String>? onlineWorkingDays,
    String? onlineStartTime,
    String? onlineEndTime,
    bool? onlineHasBreak,
    String? onlineBreakStartTime,
    String? onlineBreakEndTime,
    List<Map<String, String>>? onlineBreaks,
    int? inPersonBufferMinutes,
    int? onlineBufferMinutes,
    int? maxAppointmentsPerDay,
    bool? allowSimultaneousOnlineAndInPerson,
    Map<String, List<Map<String, dynamic>>>? blockedTimeRanges,
    List<String>? slots,
    bool applyToUpcomingDays = true,
  }) async {
    final payload = <String, dynamic>{
      'dentistId': dentistId,
      'workingDays': workingDays,
      'startTime': startTime,
      'endTime': endTime,
      'slotDurationMinutes': inPersonDurationMinutes ?? slotDurationMinutes,
      'hasBreak': hasBreak,
      if (hasBreak && breakStartTime != null) 'breakStartTime': breakStartTime,
      if (hasBreak && breakEndTime != null) 'breakEndTime': breakEndTime,
      if (breaks != null) 'breaks': breaks,
      if (inPersonEnabled != null) 'inPersonEnabled': inPersonEnabled,
      if (inPersonDurationMinutes != null) 'inPersonDurationMinutes': inPersonDurationMinutes,
      if (onlineEnabled != null) 'onlineEnabled': onlineEnabled,
      if (onlineDurationMinutes != null) 'onlineDurationMinutes': onlineDurationMinutes,
      if (useSeparateOnlineHours != null) 'useSeparateOnlineHours': useSeparateOnlineHours,
      if (onlineWorkingDays != null) 'onlineWorkingDays': onlineWorkingDays,
      if (onlineStartTime != null) 'onlineStartTime': onlineStartTime,
      if (onlineEndTime != null) 'onlineEndTime': onlineEndTime,
      if (onlineHasBreak != null) 'onlineHasBreak': onlineHasBreak,
      if (onlineBreakStartTime != null) 'onlineBreakStartTime': onlineBreakStartTime,
      if (onlineBreakEndTime != null) 'onlineBreakEndTime': onlineBreakEndTime,
      if (onlineBreaks != null) 'onlineBreaks': onlineBreaks,
      if (inPersonBufferMinutes != null) 'inPersonBufferMinutes': inPersonBufferMinutes,
      if (onlineBufferMinutes != null) 'onlineBufferMinutes': onlineBufferMinutes,
      'maxAppointmentsPerDay': maxAppointmentsPerDay,
      if (allowSimultaneousOnlineAndInPerson != null)
        'allowSimultaneousOnlineAndInPerson': allowSimultaneousOnlineAndInPerson,
      if (blockedTimeRanges != null) 'blockedTimeRanges': blockedTimeRanges,
      if (slots != null) 'slots': slots,
      'applyToUpcomingDays': applyToUpcomingDays,
    };

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/schedule'));
      final response = await http.put(
        uri,
        headers: _headers,
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body);
      }
      if (response.statusCode == 400 || response.statusCode == 403) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      debugPrint('Express updateDoctorSchedule notice: $e');
    }

    // Supabase Fallback: persist strictly to doctor_scheduling_settings (NEVER write scheduling data to users.device_token)
    try {
      final client = Supabase.instance.client;
      final resolved = await _resolveCanonicalDoctorIdsSupabase(client, dentistId);
      final canonicalDentistId = resolved['dentistId'] ?? dentistId;
      final effectiveBreaks = breaks ??
          (hasBreak && breakStartTime != null && breakEndTime != null
              ? [
                  {'startTime': breakStartTime, 'endTime': breakEndTime, 'label': 'Lunch Break'},
                ]
              : <Map<String, String>>[]);
      await client.from('doctor_scheduling_settings').upsert({
        'dentist_id': canonicalDentistId,
        'working_days': workingDays,
        'start_time': startTime,
        'end_time': endTime,
        'breaks': effectiveBreaks,
        'default_duration_minutes': inPersonDurationMinutes ?? slotDurationMinutes,
        'in_person_enabled': inPersonEnabled ?? true,
        'in_person_duration_minutes': inPersonDurationMinutes ?? slotDurationMinutes,
        'online_enabled': onlineEnabled ?? true,
        'online_duration_minutes': onlineDurationMinutes ?? 20,
        'online_working_days': onlineWorkingDays,
        'online_start_time': onlineStartTime,
        'online_end_time': onlineEndTime,
        'in_person_buffer_minutes': inPersonBufferMinutes ?? 10,
        'online_buffer_minutes': onlineBufferMinutes ?? 5,
        'max_appointments_per_day': maxAppointmentsPerDay,
        'allow_simultaneous_online_and_in_person': allowSimultaneousOnlineAndInPerson ?? false,
        if (blockedTimeRanges != null) 'blocked_time_ranges': blockedTimeRanges,
        'updated_at': DateTime.now().toIso8601String(),
      }, onConflict: 'dentist_id');
      return {'success': true, 'message': 'Schedule saved to Supabase.', 'schedule': payload};
    } catch (e) {
      debugPrint('Supabase direct updateDoctorSchedule notice: $e');
    }
    return {'success': false, 'message': 'Failed to save schedule.'};
  }

  /// Acquire a temporary atomic slot lock before booking confirmation
  Future<Map<String, dynamic>> acquireSlotLock({
    required String dentistId,
    required String patientId,
    required String date,
    required String timeSlot,
    String consultationType = 'In-Person',
    String? releasedSlotId,
    int ttlSeconds = 300,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/locks'));
      final response = await http.post(
        uri,
        headers: _headersWithUser(patientId),
        body: jsonEncode({
          'dentistId': dentistId,
          'patientId': patientId,
          'date': date.contains('T') ? date.split('T').first : date,
          'timeSlot': timeSlot.trim(),
          'consultationType': consultationType,
          if (releasedSlotId != null && releasedSlotId.trim().isNotEmpty)
            'releasedSlotId': releasedSlotId.trim(),
          'ttlSeconds': ttlSeconds,
        }),
      ).timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (e) {
      debugPrint('acquireSlotLock notice: $e');
      return {
        'success': false,
        'reason': 'NETWORK_ERROR',
        'message': 'Could not reserve time slot. Please try again.',
      };
    }
  }

  /// Release an active temporary slot lock when patient cancels or changes selection
  Future<Map<String, dynamic>> releaseSlotLock({
    required String lockId,
    String? patientId,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/appointments/locks/$lockId')).replace(
        queryParameters: {
          if (patientId != null && patientId.isNotEmpty) 'patientId': patientId,
        },
      );
      final response = await http.delete(
        uri,
        headers: _headersWithUser(patientId),
      ).timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (e) {
      debugPrint('releaseSlotLock notice: $e');
      return {'success': false};
    }
  }

  /// Fetch active unexpired released early-completion slots for a doctor and date
  Future<Map<String, dynamic>> fetchReleasedSlots({
    required String dentistId,
    required String date,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/released-slots')).replace(
        queryParameters: {
          'dentistId': dentistId,
          'date': date.contains('T') ? date.split('T').first : date,
        },
      );
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      }
    } catch (e) {
      debugPrint('fetchReleasedSlots notice: $e');
    }
    return {'success': false, 'releasedSlots': const []};
  }

  /// Fetch patient earlier-slot notification preferences
  Future<Map<String, dynamic>> fetchPatientDoctorPreferences({
    required String patientId,
    String? dentistId,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/doctor-preferences')).replace(
        queryParameters: {
          'patientId': patientId,
          if (dentistId != null && dentistId.isNotEmpty) 'dentistId': dentistId,
        },
      );
      final response = await http.get(uri, headers: _headersWithUser(patientId)).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
      }
    } catch (e) {
      debugPrint('fetchPatientDoctorPreferences notice: $e');
    }
    return {'success': false, 'preferences': const []};
  }

  /// Save/update patient favorite & earlier-slot notification preference for a doctor
  Future<Map<String, dynamic>> upsertPatientDoctorPreference({
    required String patientId,
    required String dentistId,
    bool isFavorite = false,
    bool notifyEarlierSlots = false,
    String preferredConsultationType = 'Any',
    String? preferredDate,
    int? earliestTimeMin,
    int? latestTimeMin,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/patient/doctor-preferences'));
      final response = await http.put(
        uri,
        headers: _headersWithUser(patientId),
        body: jsonEncode({
          'patientId': patientId,
          'dentistId': dentistId,
          'isFavorite': isFavorite,
          'notifyEarlierSlots': notifyEarlierSlots,
          'preferredConsultationType': preferredConsultationType,
          if (preferredDate != null && preferredDate.isNotEmpty) 'preferredDate': preferredDate,
          if (earliestTimeMin != null) 'earliestTimeMin': earliestTimeMin,
          if (latestTimeMin != null) 'latestTimeMin': latestTimeMin,
        }),
      ).timeout(const Duration(seconds: 35));
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (e) {
      debugPrint('upsertPatientDoctorPreference notice: $e');
      return {'success': false, 'message': 'Failed to save notification preference.'};
    }
  }

  /// Fetch All Blocked Dates for a Doctor
  Future<Map<String, dynamic>> fetchBlockedDates({required String dentistId}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/blocked-dates'))
          .replace(queryParameters: {'dentistId': dentistId});
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('assignment_history', decoded['pagination']);
        }
        return decoded;
      }
    } catch (e) {
      debugPrint('Express fetchBlockedDates notice: $e');
    }

    try {
      final client = Supabase.instance.client;
      final resolved = await _resolveCanonicalDoctorIdsSupabase(client, dentistId);
      final canonicalId = resolved['dentistId'] ?? dentistId;
      final userId = resolved['userId'];
      final idsToMatch = <String>{dentistId, canonicalId, if (userId != null) userId};
      final idFilter = idsToMatch.map((id) => 'dentist_id.eq.$id').join(',');
      final records = await client
          .from('doctor_availability')
          .select('*')
          .or(idFilter)
          .eq('is_blocked', true)
          .order('date', ascending: true);
      return {'success': true, 'blockedDates': records};
    } catch (e) {
      debugPrint('Supabase direct fetchBlockedDates notice: $e');
      return {'success': false, 'blockedDates': const []};
    }
  }

  /// Save or Publish Doctor Availability (Express API with 35s timeout & Direct Supabase Fallback)
  Future<Map<String, dynamic>> saveDoctorAvailability({
    required String dentistId,
    required String date,
    required List<String> slots,
    List<String>? dates,
    String startTime = '09:00 AM',
    String endTime = '05:00 PM',
    int slotDurationMinutes = 30,
    bool hasBreak = true,
    String? breakStartTime,
    String? breakEndTime,
    List<String>? workingDays,
    bool isBlocked = false,
    String? blockedReason,
    String dayOfWeek = '',
  }) async {
    final cleanDate = date.contains('T') ? date.split('T').first : date;
    final payload = {
      'dentistId': dentistId,
      'date': cleanDate,
      if (dates != null && dates.isNotEmpty) 'dates': dates,
      'dayOfWeek': dayOfWeek,
      'startTime': startTime,
      'endTime': endTime,
      'slotDurationMinutes': slotDurationMinutes,
      'hasBreak': hasBreak,
      if (breakStartTime != null) 'breakStartTime': breakStartTime,
      if (breakEndTime != null) 'breakEndTime': breakEndTime,
      if (workingDays != null) 'workingDays': workingDays,
      'slots': slots,
      'isBlocked': isBlocked,
      if (blockedReason != null) 'blockedReason': blockedReason,
    };

    // 1. Primary Express Backend Call
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability'));
      final body = jsonEncode(payload);
      final httpClient = debugHttpClient;
      final response = await (httpClient != null
              ? httpClient.post(uri, headers: _headers, body: body)
              : http.post(uri, headers: _headers, body: body))
          .timeout(const Duration(seconds: 35));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body);
      }
      if (response.statusCode == 400 || response.statusCode == 403) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      debugPrint('Express saveDoctorAvailability notice: $e');
    }

    // 2. Direct Supabase Fallback
    try {
      final client = Supabase.instance.client;
      final resolved = await _resolveCanonicalDoctorIdsSupabase(client, dentistId);
      final canonicalId = resolved['dentistId'] ?? dentistId;

      // Scheduling preferences are persisted by Express /doctor-availability and doctor_scheduling_settings
      // (never read or write restricted users.device_token from the client).

      final targetDates = (dates != null && dates.isNotEmpty) ? dates : [cleanDate];
      dynamic lastRes;
      for (final d in targetDates) {
        lastRes = await client.from('doctor_availability').upsert({
          'dentist_id': canonicalId,
          'date': d.contains('T') ? d.split('T').first : d,
          'day_of_week': dayOfWeek,
          'start_time': startTime,
          'end_time': endTime,
          'slot_duration_minutes': slotDurationMinutes,
          'slots': slots,
          'is_blocked': isBlocked,
          'blocked_reason': isBlocked ? blockedReason : null,
          'updated_at': DateTime.now().toIso8601String(),
        }, onConflict: 'dentist_id,date').select().single();
      }

      return {'success': true, 'message': 'Availability saved successfully.', 'availability': lastRes};
    } catch (e) {
      debugPrint('Supabase direct saveDoctorAvailability notice: $e');
      return {'success': false, 'message': 'Failed to save doctor availability: $e'};
    }
  }

  /// Block or Unblock specific doctor date(s) (Express with Direct Supabase Fallback)
  Future<Map<String, dynamic>> blockDoctorDate({
    required String dentistId,
    required String date,
    List<String>? dates,
    String reason = 'Doctor on Leave / Clinic Closed',
    bool isBlocked = true,
  }) async {
    final cleanDate = date.contains('T') ? date.split('T').first : date;
    final cleanDates = dates?.map((d) => d.contains('T') ? d.split('T').first : d).toList();

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/block-date'));
      final response = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode({
          'dentistId': dentistId,
          'date': cleanDate,
          if (cleanDates != null && cleanDates.isNotEmpty) 'dates': cleanDates,
          'reason': reason,
          'isBlocked': isBlocked,
        }),
      ).timeout(const Duration(seconds: 35));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return jsonDecode(response.body);
      }
      if (response.statusCode == 400 || response.statusCode == 403) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      debugPrint('Express blockDoctorDate notice: $e');
    }

    try {
      final client = Supabase.instance.client;
      final resolved = await _resolveCanonicalDoctorIdsSupabase(client, dentistId);
      final canonicalId = resolved['dentistId'] ?? dentistId;
      final targets = (cleanDates != null && cleanDates.isNotEmpty) ? cleanDates : [cleanDate];
      dynamic lastRes;
      for (final d in targets) {
        lastRes = await client.from('doctor_availability').upsert({
          'dentist_id': canonicalId,
          'date': d,
          'is_blocked': isBlocked,
          'blocked_reason': isBlocked ? reason : null,
          if (isBlocked) 'slots': <String>[],
          'updated_at': DateTime.now().toIso8601String(),
        }, onConflict: 'dentist_id,date').select().single();
      }

      return {
        'success': true,
        'isBlocked': isBlocked,
        'message': isBlocked ? 'Date blocked successfully.' : 'Date unblocked successfully.',
        'availability': lastRes,
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to update blocked date status: $e'};
    }
  }

  /// Unblock a previously blocked doctor date (Express DELETE with Direct Supabase Fallback)
  Future<Map<String, dynamic>> unblockDoctorDate({
    required String dentistId,
    required String date,
  }) async {
    final cleanDate = date.contains('T') ? date.split('T').first : date;
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability/block-date'))
          .replace(queryParameters: {'dentistId': dentistId, 'date': cleanDate});
      final response = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['pagination'] is Map) {
          _recordPagination('doctor_availability', decoded['pagination']);
        }
        return decoded;
      }
      if (response.statusCode == 400 || response.statusCode == 403) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      debugPrint('Express unblockDoctorDate notice: $e');
    }

    return blockDoctorDate(dentistId: dentistId, date: cleanDate, isBlocked: false);
  }

  /// Delete Doctor Availability for a date
  Future<bool> deleteDoctorAvailability({
    required String dentistId,
    required String date,
  }) async {
    final cleanDate = date.contains('T') ? date.split('T').first : date;

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctor-availability'))
          .replace(queryParameters: {'dentistId': dentistId, 'date': cleanDate});
      final response = await http.delete(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) return true;
    } catch (_) {}

    try {
      final resolved = await _resolveCanonicalDoctorIdsSupabase(Supabase.instance.client, dentistId);
      final canonicalId = resolved['dentistId'] ?? dentistId;
      await Supabase.instance.client
          .from('doctor_availability')
          .delete()
          .eq('dentist_id', canonicalId)
          .eq('date', cleanDate);
      return true;
    } catch (_) {
      return false;
    }
  }

  // =========================================================================
  // MULTI-SPECIALTY HEALTHCARE PLATFORM APIs (Medical Specialties, Profiles & Departments)
  // =========================================================================

  /// Fetch all medical specialties (Cached Express API first, 24/7 Supabase & Default Catalog Fallback)
  Future<List<Map<String, dynamic>>> fetchMedicalSpecialties({bool activeOnly = false}) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/specialties')).replace(
        queryParameters: {if (activeOnly) 'activeOnly': 'true'},
      );
      final response = await http.get(uri, headers: _headers).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['specialties'] is List) {
          return List<Map<String, dynamic>>.from(data['specialties']);
        }
      }
    } catch (e) {
      debugPrint('Express fetchMedicalSpecialties notice: $e');
    }

    try {
      final client = Supabase.instance.client;
      var query = client.from('medical_specialties').select(
            'id, code, name, department, description, icon, default_qualifications, consultation_types, sub_specialties, is_active, display_order',
          );
      if (activeOnly) {
        query = query.eq('is_active', true);
      }
      final rows = await query.order('display_order', ascending: true);
      if (rows.isNotEmpty) {
        return List<Map<String, dynamic>>.from(rows);
      }
    } catch (e) {
      debugPrint('Supabase direct fetchMedicalSpecialties notice: $e');
    }

    const defaults = MedicalSpecialtyModel.defaultSpecialties;
    return (activeOnly ? defaults.where((s) => s.isActive) : defaults)
        .map((s) => s.toJson())
        .toList();
  }

  /// Admin: Create a new Medical Specialty
  Future<Map<String, dynamic>> createMedicalSpecialty(Map<String, dynamic> data) async {
    final name = (data['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      return {'success': false, 'message': 'Specialty name is required.'};
    }
    final code = (data['code'] ?? name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')).toString();

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/specialties'));
      final response = await http.post(
        uri,
        headers: _headers,
        body: jsonEncode({...data, 'code': code}),
      ).timeout(const Duration(seconds: 35));
      Map<String, dynamic> decoded = <String, dynamic>{};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) decoded = Map<String, dynamic>.from(raw);
      } catch (_) {}
      if (response.statusCode == 200 || response.statusCode == 201) {
        return decoded;
      }
      return {
        'success': false,
        'message': (decoded['message'] ?? 'Failed to create medical specialty (HTTP ${response.statusCode})').toString(),
      };
    } catch (e) {
      debugPrint('Express createMedicalSpecialty error: $e');
      return {'success': false, 'message': 'Failed to create medical specialty. Please check your connection.'};
    }
  }

  /// Admin: Update an existing Medical Specialty (Express-authoritative)
  Future<Map<String, dynamic>> updateMedicalSpecialty(String id, Map<String, dynamic> data) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/specialties/$id'));
      final response = await http.put(
        uri,
        headers: _headers,
        body: jsonEncode(data),
      ).timeout(const Duration(seconds: 35));
      Map<String, dynamic> decoded = <String, dynamic>{};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) decoded = Map<String, dynamic>.from(raw);
      } catch (_) {}
      if (response.statusCode == 200) {
        return decoded;
      }
      return {
        'success': false,
        'message': (decoded['message'] ?? 'Failed to update medical specialty (HTTP ${response.statusCode})').toString(),
      };
    } catch (e) {
      debugPrint('Express updateMedicalSpecialty error: $e');
      return {'success': false, 'message': 'Failed to update medical specialty. Please check your connection.'};
    }
  }

  /// Admin: Toggle Medical Specialty Active Status (Express-authoritative; never fakes success)
  Future<bool> toggleMedicalSpecialtyStatus(String id, bool isActive) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/specialties/$id/status'));
      final response = await http.patch(
        uri,
        headers: _headers,
        body: jsonEncode({'isActive': isActive}),
      ).timeout(const Duration(seconds: 35));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      debugPrint('Express toggleMedicalSpecialtyStatus error: $e');
      return false;
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String doctorId, Map<String, dynamic> updates)?
      debugUpdateDoctorProfileOverride;

  /// Update Doctor Professional Profile returning full result payload (including uploaded profilePhoto URL or error code)
  Future<Map<String, dynamic>> updateDoctorProfileWithResult(
    String doctorId,
    Map<String, dynamic> updates,
  ) async {
    final override = debugUpdateDoctorProfileOverride;
    if (override != null) {
      return override(doctorId, updates);
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/doctors/$doctorId/profile'));
      final body = jsonEncode(updates);
      final httpClient = debugHttpClient;
      final response = await (httpClient != null
              ? httpClient.put(uri, headers: _headersWithUser(), body: body)
              : http.put(uri, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));
      Map<String, dynamic> data = <String, dynamic>{};
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) data = parsed;
      } catch (_) {}
      if (response.statusCode == 200 && data['success'] != false) {
        return {
          'success': true,
          ...data,
        };
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Failed to update doctor profile. Please try again.',
      };
    } catch (e) {
      debugPrint('Express updateDoctorProfile notice: $e');
      // Direct Supabase dentists.update / users.update fallback removed:
      // Express PUT /doctors/:id/profile updates both dentists and users authoritatively
      // and never reports success when a required user profile update fails.
      return {
        'success': false,
        'message': 'Failed to update doctor profile. Please try again.',
      };
    }
  }

  /// Update Doctor Professional Profile (Specialty, Qualification, Experience, Clinic, Fee, Status)
  Future<bool> updateDoctorProfileApi(String doctorId, Map<String, dynamic> updates) async {
    final res = await updateDoctorProfileWithResult(doctorId, updates);
    return res['success'] == true;
  }

  /// Update Clinic Medical Departments
  Future<bool> updateClinicDepartmentsApi(String clinicId, List<String> departments) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId/departments'));
      final response = await http.patch(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode({'departments': departments}),
      ).timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) return true;
    } catch (_) {}

    try {
      await Supabase.instance.client
          .from('clinics')
          .update({'departments': departments})
          .eq('id', clinicId);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Add & persist a new Doctor directly under a Clinic (supports multiple doctors per clinic)
  Future<Map<String, dynamic>> addClinicDoctorApi({
    required String clinicId,
    required String clinicName,
    required String name,
    required String phone,
    String? email,
    required String specialty,
    String? qualification,
    int experienceYears = 5,
    String? licenseNumber,
    String? consultationFee,
    String? bio,
    String? city,
    String? pincode,
    List<String>? languages,
  }) async {
    final resolvedClinicId = clinicId.trim().isNotEmpty ? clinicId.trim() : 'default';
    final payload = {
      'clinicName': clinicName.trim(),
      'name': name.trim(),
      'phone': phone.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      'specialty': specialty.trim(),
      if (qualification != null && qualification.trim().isNotEmpty) 'qualification': qualification.trim(),
      'experienceYears': experienceYears,
      if (licenseNumber != null && licenseNumber.trim().isNotEmpty) 'licenseNumber': licenseNumber.trim(),
      if (consultationFee != null && consultationFee.trim().isNotEmpty) 'consultationFee': consultationFee.trim(),
      if (bio != null && bio.trim().isNotEmpty) 'bio': bio.trim(),
      if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
      if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
      if (languages != null && languages.isNotEmpty) 'languages': languages,
    };
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$resolvedClinicId/doctors'));
      final response = await http
          .post(uri, headers: _headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 35));
      final data = jsonDecode(response.body);
      if (response.statusCode == 200 || response.statusCode == 201) {
        return Map<String, dynamic>.from(data);
      }
      return {
        'success': false,
        'message': (data is Map ? data['message'] : null) ?? 'Failed to add doctor to clinic.'
      };
    } catch (e) {
      debugPrint('addClinicDoctorApi fallback notice: $e');
      return await registerUser(
        name: name.trim(),
        phone: phone.trim(),
        email: email,
        role: 'Dentist',
        specialty: specialty.trim(),
        qualification: qualification,
        experienceYears: experienceYears,
        licenseNumber: licenseNumber,
        clinicId: clinicId.trim().isNotEmpty ? clinicId.trim() : null,
        clinicName: clinicName.trim(),
        consultationFee: consultationFee,
        bio: bio,
        city: city,
        pincode: pincode,
        languages: languages,
      );
    }
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required String doctorId,
    required String clinicName,
  })? debugAssociateClinicDoctorOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required String doctorId,
  })? debugRemoveDoctorFromClinicOverride;

  /// Associate an existing GS HEALTH Doctor with a Clinic without creating a duplicate account
  Future<Map<String, dynamic>> associateClinicDoctorWithResult({
    required String clinicId,
    required String doctorId,
    required String clinicName,
    String? specialty,
    String? consultationFee,
    List<String>? availableDays,
    List<String>? availableSlots,
  }) async {
    final cleanClinicId = clinicId.trim();
    if (cleanClinicId.isEmpty || cleanClinicId == 'default') {
      return {
        'success': false,
        'message': 'A valid registered Clinic ID is required to associate a doctor.',
      };
    }
    final override = debugAssociateClinicDoctorOverride;
    if (override != null) {
      return override(clinicId: cleanClinicId, doctorId: doctorId, clinicName: clinicName);
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanClinicId/doctors/associate'));
      final response = await _httpPost(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode({
          'doctorId': doctorId,
          'clinicName': clinicName,
          if (specialty != null) 'specialty': specialty,
          if (availableDays != null) 'availableDays': availableDays,
          if (availableSlots != null) 'availableSlots': availableSlots,
        }),
      ).timeout(const Duration(seconds: 35));
      dynamic decoded;
      try {
        decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      } catch (_) {}
      final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if ((response.statusCode == 200 || response.statusCode == 201) && data['success'] != false) {
        return {
          'success': true,
          if (data['doctor'] != null) 'doctor': data['doctor'],
          'message': data['message'] ?? 'Doctor associated with clinic.',
        };
      }
      return {
        'success': false,
        'status': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Failed to associate doctor with clinic (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to associate doctor right now. Please try again.',
      };
    }
  }

  /// Associate an existing GS HEALTH Doctor with a Clinic without creating a duplicate account
  Future<bool> associateClinicDoctorApi({
    required String clinicId,
    required String doctorId,
    required String clinicName,
    String? specialty,
    String? consultationFee,
    List<String>? availableDays,
    List<String>? availableSlots,
  }) async {
    final res = await associateClinicDoctorWithResult(
      clinicId: clinicId,
      doctorId: doctorId,
      clinicName: clinicName,
      specialty: specialty,
      consultationFee: consultationFee,
      availableDays: availableDays,
      availableSlots: availableSlots,
    );
    return res['success'] == true;
  }

  /// Disassociate a Doctor from a Clinic while preserving global Doctor account and Patient records
  Future<Map<String, dynamic>> removeDoctorFromClinicWithResult({
    required String clinicId,
    required String doctorId,
  }) async {
    final cleanClinicId = clinicId.trim();
    if (cleanClinicId.isEmpty || cleanClinicId == 'default') {
      return {
        'success': false,
        'message': 'A valid registered Clinic ID is required to remove doctor association.',
      };
    }
    final override = debugRemoveDoctorFromClinicOverride;
    if (override != null) {
      return override(clinicId: cleanClinicId, doctorId: doctorId);
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanClinicId/doctors/$doctorId'));
      final response = await _httpDelete(
        uri,
        headers: _headersWithUser(),
      ).timeout(const Duration(seconds: 35));
      dynamic decoded;
      try {
        decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      } catch (_) {}
      final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if (response.statusCode == 200 && data['success'] != false) {
        return {
          'success': true,
          if (data['doctor'] != null) 'doctor': data['doctor'],
          'message': data['message'] ?? 'Doctor association removed.',
        };
      }
      return {
        'success': false,
        'status': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Failed to remove doctor association (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to remove doctor association right now. Please try again.',
      };
    }
  }

  /// Disassociate a Doctor from a Clinic while preserving global Doctor account and Patient records
  Future<bool> removeDoctorFromClinicApi({
    required String clinicId,
    required String doctorId,
  }) async {
    final res = await removeDoctorFromClinicWithResult(
      clinicId: clinicId,
      doctorId: doctorId,
    );
    return res['success'] == true;
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  })? debugUploadClinicCoverPhotoOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
  })? debugRemoveClinicCoverPhotoOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      debugUpdateClinicProfileOverride;

  /// Upload a clinic cover photo (JPG, JPEG, PNG, WebP <= 5 MB) to Supabase Cloud Storage via backend API.
  Future<Map<String, dynamic>> uploadClinicCoverPhoto({
    required String clinicId,
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    final override = debugUploadClinicCoverPhotoOverride;
    if (override != null) {
      return override(
        clinicId: clinicId,
        bytes: bytes,
        fileName: fileName,
        mimeType: mimeType,
      );
    }

    final cleanId = clinicId.trim();
    if (cleanId.isEmpty || cleanId.startsWith('LOCAL-')) {
      return {
        'success': false,
        'message': 'Clinic profile ID is missing. Please refresh and try again.',
      };
    }
    if (bytes.isEmpty) {
      return {'success': false, 'message': 'Selected cover photo is empty.'};
    }
    if (bytes.length > 5 * 1024 * 1024) {
      return {'success': false, 'message': 'Cover photo exceeds the 5 MB maximum limit.'};
    }

    final b64 = base64Encode(bytes);
    final dataUri = 'data:$mimeType;base64,$b64';

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanId/cover-photo'));
      final response = await http
          .post(
            uri,
            headers: _headersWithUser(),
            body: jsonEncode({
              'imageData': dataUri,
              'fileName': fileName,
              'mimeType': mimeType,
            }),
          )
          .timeout(const Duration(seconds: 35));

      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {}

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final url = (body['coverImageUrl'] ??
                body['cover_image_url'] ??
                body['clinic']?['coverImageUrl'] ??
                body['clinic']?['cover_image_url'] ??
                '')
            .toString()
            .trim();
        if (url.isNotEmpty) {
          return {
            'success': true,
            'coverImageUrl': url,
            'storagePath': body['storagePath'] ?? '',
            'clinic': body['clinic'],
          };
        }
      }
      // Do NOT fallback on 4xx client validation/authorization errors
      if (response.statusCode >= 400 && response.statusCode < 500) {
        return {
          'success': false,
          'code': body['code'],
          'message': body['message']?.toString() ?? 'Cover photo upload was rejected.',
        };
      }
      return {
        'success': false,
        'code': body['code'] ?? 'COVER_IMAGE_UPLOAD_FAILED',
        'message': body['message']?.toString() ?? 'Failed to upload cover photo to storage.',
      };
    } catch (e) {
      debugPrint('uploadClinicCoverPhoto API notice ($e), attempting 24/7 Supabase Storage fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          final ext = mimeType == 'image/png'
              ? 'png'
              : (mimeType == 'image/webp' ? 'webp' : 'jpg');
          final safeId = cleanId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '');
          final path = 'clinic-covers/$safeId/${DateTime.now().millisecondsSinceEpoch}.$ext';
          await sb.storage.from('dentaguru-storage').uploadBinary(
                path,
                bytes,
                fileOptions: FileOptions(contentType: mimeType, upsert: true),
              );
          final publicUrl = sb.storage.from('dentaguru-storage').getPublicUrl(path);
          if (publicUrl.trim().isNotEmpty) {
            try {
              await sb.from('clinics').update({
                'cover_image_url': publicUrl.trim(),
                'updated_at': DateTime.now().toIso8601String(),
              }).eq('id', cleanId);
            } catch (_) {}
            return {
              'success': true,
              'coverImageUrl': publicUrl.trim(),
              'storagePath': path,
            };
          }
        } catch (sbErr) {
          debugPrint('uploadClinicCoverPhoto Supabase fallback error: $sbErr');
        }
      }
      return {
        'success': false,
        'message': 'Could not upload cover photo right now. Please try again.',
      };
    }
  }

  /// Remove the clinic's saved cover photo cleanly on backend & Supabase without touching other clinic fields.
  Future<Map<String, dynamic>> removeClinicCoverPhoto({
    required String clinicId,
  }) async {
    final override = debugRemoveClinicCoverPhotoOverride;
    if (override != null) {
      return override(clinicId: clinicId);
    }

    final cleanId = clinicId.trim();
    if (cleanId.isEmpty || cleanId.startsWith('LOCAL-')) {
      return {'success': true, 'coverImageUrl': ''};
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanId/cover-photo'));
      final response = await http
          .delete(uri, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return {'success': true, 'coverImageUrl': ''};
      }
      if (response.statusCode >= 400 && response.statusCode < 500) {
        Map<String, dynamic> body = {};
        try {
          body = jsonDecode(response.body) as Map<String, dynamic>;
        } catch (_) {}
        return {
          'success': false,
          'message': body['message']?.toString() ?? 'Unable to remove cover photo.',
        };
      }
    } catch (_) {}

    final sb = SupabaseService.safeClient;
    if (sb != null) {
      try {
        await sb.from('clinics').update({
          'cover_image_url': '',
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('id', cleanId);
        return {'success': true, 'coverImageUrl': ''};
      } catch (_) {}
    }

    return {'success': false, 'message': 'Unable to remove cover photo right now.'};
  }

  /// Update clinic profile details (name, complete address, city/district/state/pincode/country, lat/lng, placeId, cover, departments & featured flags)
  Future<Map<String, dynamic>> updateClinicProfileApi({
    required String clinicId,
    required String clinicName,
    required String location,
    String? city,
    String? district,
    String? state,
    String? pincode,
    String? country,
    double? latitude,
    double? longitude,
    String? placeId,
    bool clearLocation = false,
    String? coverImageUrl,
    bool removeCoverPhoto = false,
    List<String>? departmentIds,
    List<String>? departments,
    bool? isFeatured,
    String? featuredPlan,
  }) async {
    final cleanId = clinicId.trim();
    final payload = <String, dynamic>{
      'clinicName': clinicName.trim(),
      'clinic_name': clinicName.trim(),
      'location': location.trim(),
      'clinicAddress': location.trim(),
      if (city != null) 'city': city.trim(),
      if (district != null) 'district': district.trim(),
      if (state != null) 'state': state.trim(),
      if (pincode != null) 'pincode': pincode.trim(),
      if (country != null && country.trim().isNotEmpty) 'country': country.trim(),
      if (clearLocation) 'clearLocation': true,
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
      if (placeId != null) 'placeId': placeId.trim(),
      if (placeId != null) 'place_id': placeId.trim(),
      if (placeId != null && ClinicDirectionsHelper.isGoogleMapsUrl(placeId))
        'mapsUrl': placeId.trim(),
      'updated_at': DateTime.now().toIso8601String(),
      if (removeCoverPhoto) ...{
        'removeCoverPhoto': true,
        'coverImageUrl': '',
        'cover_image_url': '',
      } else if (coverImageUrl != null && coverImageUrl.trim().isNotEmpty) ...{
        'coverImageUrl': coverImageUrl.trim(),
        'cover_image_url': coverImageUrl.trim(),
      },
      if (departmentIds != null) 'departmentIds': departmentIds,
      if (departments != null) 'departments': departments,
      if (departments != null) 'services': departments,
      if (isFeatured != null) 'is_featured': isFeatured,
      if (featuredPlan != null && featuredPlan.trim().isNotEmpty) 'featured_plan': featuredPlan.trim(),
    };

    final override = debugUpdateClinicProfileOverride;
    if (override != null) {
      return override({'clinicId': cleanId, ...payload});
    }

    if (cleanId.isEmpty || cleanId.startsWith('LOCAL-')) {
      return {
        'success': false,
        'message': 'A valid registered Clinic ID is required to update clinic details.',
      };
    }

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$cleanId'));
      final response = await _httpPut(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 35));
      dynamic decoded;
      try {
        decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
      } catch (_) {}
      final data = decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
      if (response.statusCode >= 200 && response.statusCode < 300 && data['success'] != false) {
        return {
          'success': true,
          'clinic': data['clinic'] ?? decoded,
        };
      }
      return {
        'success': false,
        'status': response.statusCode,
        if (data['code'] != null) 'code': data['code'],
        'message': data['message'] ?? 'Failed to update clinic details (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      debugPrint('⚠️ updateClinicProfileApi HTTP notice ($e).');
    }

    return {
      'success': false,
      'message': 'Unable to save clinic details right now. Please try again.',
    };
  }

  static const Map<String, String> _languageAliases = <String, String>{
    'en': 'english',
    'eng': 'english',
    'english': 'english',
    'hi': 'hindi',
    'hin': 'hindi',
    'hindi': 'hindi',
    'te': 'telugu',
    'tel': 'telugu',
    'telugu': 'telugu',
    'ta': 'tamil',
    'tam': 'tamil',
    'tamil': 'tamil',
    'kn': 'kannada',
    'kan': 'kannada',
    'kannada': 'kannada',
    'ml': 'malayalam',
    'mal': 'malayalam',
    'malayalam': 'malayalam',
    'mr': 'marathi',
    'mar': 'marathi',
    'marathi': 'marathi',
    'bn': 'bengali',
    'ben': 'bengali',
    'bangla': 'bengali',
    'bengali': 'bengali',
    'gu': 'gujarati',
    'guj': 'gujarati',
    'gujarati': 'gujarati',
    'pa': 'punjabi',
    'pan': 'punjabi',
    'panjabi': 'punjabi',
    'punjabi': 'punjabi',
    'ur': 'urdu',
    'urd': 'urdu',
    'urdu': 'urdu',
    'or': 'odia',
    'ori': 'odia',
    'oriya': 'odia',
    'odia': 'odia',
  };

  static const Map<String, String> _canonicalLanguageDisplayNames = <String, String>{
    'english': 'English',
    'hindi': 'Hindi',
    'telugu': 'Telugu',
    'tamil': 'Tamil',
    'kannada': 'Kannada',
    'malayalam': 'Malayalam',
    'marathi': 'Marathi',
    'bengali': 'Bengali',
    'gujarati': 'Gujarati',
    'punjabi': 'Punjabi',
    'urdu': 'Urdu',
    'odia': 'Odia',
  };

  /// Splits raw language input (List, JSON string, Postgres `{...}` array, or delimited text) into trimmed tokens.
  static List<String> splitRawLanguages(dynamic raw) {
    final List<String> tokens = <String>[];
    void addString(String s) {
      final trimmed = s.trim();
      if (trimmed.isEmpty) return;
      if (trimmed.startsWith('[')) {
        try {
          final parsed = jsonDecode(trimmed);
          if (parsed is List) {
            for (final item in parsed) {
              if (item != null) addString(item.toString());
            }
            return;
          }
        } catch (_) {}
      } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        for (final part in trimmed.substring(1, trimmed.length - 1).split(RegExp(r'[,;/|]+'))) {
          addString(part);
        }
        return;
      }
      for (final part in trimmed.split(RegExp(r'[,;/|]+'))) {
        var clean = part.replaceAll(RegExp(r'\s+'), ' ').trim();
        if ((clean.startsWith('"') && clean.endsWith('"')) ||
            (clean.startsWith("'") && clean.endsWith("'"))) {
          clean = clean.substring(1, clean.length - 1).trim();
        }
        if (clean.isNotEmpty) {
          tokens.add(clean);
        }
      }
    }

    if (raw is Iterable) {
      for (final item in raw) {
        if (item != null) addString(item.toString());
      }
    } else if (raw != null) {
      addString(raw.toString());
    }
    return tokens;
  }

  /// Normalizes a language value for case-, space-, and format-insensitive comparisons.
  static String canonicalLanguageKey(String raw) {
    var cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    if (cleaned.isEmpty) return '';
    cleaned = cleaned.replaceAll(RegExp(r'\s*\([^)]*\)'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) return '';
    return _languageAliases[cleaned] ?? cleaned;
  }

  /// Returns canonical display name for supported languages or a cleaned label for custom languages.
  static String canonicalLanguageDisplayName(String raw) {
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return '';
    final key = canonicalLanguageKey(collapsed);
    if (key.isNotEmpty && _canonicalLanguageDisplayNames.containsKey(key)) {
      return _canonicalLanguageDisplayNames[key]!;
    }
    final withoutParen = collapsed.replaceAll(RegExp(r'\s*\([^)]*\)'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    final base = withoutParen.isNotEmpty ? withoutParen : collapsed;
    if (base == base.toLowerCase() || base == base.toUpperCase()) {
      return base
          .split(' ')
          .where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
          .join(' ');
    }
    return base;
  }

  static bool isAnyLanguageToken(String raw) {
    final key = canonicalLanguageKey(raw);
    return key.isEmpty ||
        key == 'any' ||
        key == 'any language' ||
        key == 'all' ||
        key == 'all languages';
  }

  /// Deduplicates raw language inputs using [canonicalLanguageKey] while skipping empty/"Any language" entries.
  static List<String> deduplicateLanguages(dynamic raw) {
    final seen = <String>{};
    final result = <String>[];
    for (final token in splitRawLanguages(raw)) {
      final key = canonicalLanguageKey(token);
      if (isAnyLanguageToken(key)) continue;
      if (seen.add(key)) {
        result.add(canonicalLanguageDisplayName(token));
      }
    }
    return result;
  }

  /// OR-matching across selected languages using canonical keys.
  static bool doctorLanguagesMatch(Iterable<String> doctorLangs, Iterable<String> selectedLangs) {
    final targetKeys = selectedLangs
        .expand((l) => splitRawLanguages(l))
        .map(canonicalLanguageKey)
        .where((k) => !isAnyLanguageToken(k))
        .toSet();
    if (targetKeys.isEmpty) return true;

    final docKeys = doctorLangs
        .expand((l) => splitRawLanguages(l))
        .map(canonicalLanguageKey)
        .where((k) => k.isNotEmpty)
        .toList();
    if (docKeys.isEmpty) return false;

    return targetKeys.any(
      (target) => docKeys.any((dl) => dl == target || dl.startsWith('$target ')),
    );
  }

  /// Extracts a doctor's languages from raw dentist + joined user JSON matching backend priority.
  static List<String> extractDoctorLanguagesFromRaw(Map<dynamic, dynamic> dMap, Map<dynamic, dynamic> userObj) {
    final dLangs = deduplicateLanguages(dMap['languages']);
    final uLangs = deduplicateLanguages(userObj['languages']);
    List<String> metaLangs = [];
    final devToken = (userObj['device_token'] ?? dMap['device_token'])?.toString() ?? '';
    if (devToken.trim().startsWith('{')) {
      try {
        final meta = jsonDecode(devToken);
        if (meta is Map && meta['languages'] != null) {
          metaLangs = deduplicateLanguages(meta['languages']);
        }
      } catch (_) {}
    }

    if (dLangs.length > 1 || (dLangs.length == 1 && canonicalLanguageKey(dLangs.first) != 'english')) {
      return dLangs;
    }
    if (uLangs.length > 1 || (uLangs.length == 1 && canonicalLanguageKey(uLangs.first) != 'english')) {
      return uLangs;
    }
    if (metaLangs.isNotEmpty) {
      return metaLangs;
    }
    if (dLangs.isNotEmpty) return dLangs;
    if (uLangs.isNotEmpty) return uLangs;
    return const ['English'];
  }

  /// Optional test hook for Phase 2A Supabase Realtime JWT refresh tests.
  static Future<Map<String, dynamic>> Function()? debugFetchRealtimeTokenOverride;

  static bool get hasRealtimeTokenOverride => debugFetchRealtimeTokenOverride != null;

  /// Mint or refresh short-lived Supabase Realtime JWT (`POST /api/v1/auth/realtime-token`).
  /// Sub-Admins receive HTTP 403 `CHAT_FORBIDDEN_FOR_ROLE` from the backend guard.
  Future<Map<String, dynamic>> fetchRealtimeToken() async {
    if (debugFetchRealtimeTokenOverride != null) {
      return await debugFetchRealtimeTokenOverride!();
    }
    try {
      final url = Uri.parse(ApiConstants.realtimeToken);
      final response = await _httpPost(
        url,
        headers: _headersWithUser(),
        body: jsonEncode(const <String, dynamic>{}),
      ).timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (response.statusCode == 200) {
            return decoded;
          }
          return {
            ...decoded,
            'success': false,
            'statusCode': response.statusCode,
          };
        }
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Unable to fetch Realtime token.',
      };
    } catch (e) {
      debugPrint('fetchRealtimeToken notice: $e');
      return {'success': false, 'message': 'Unable to fetch Realtime token.'};
    }
  }

  /// Optional test overrides for deterministic widget testing of Doctor & Admin Visits Calendars.
  static Future<Map<String, dynamic>> Function({
    required String doctorId,
    String? date,
    String? month,
    String? consultationType,
    String? status,
    String? specialty,
    bool? referredOnly,
  })? debugDoctorVisitsCalendarOverride;

  static Future<Map<String, dynamic>> Function({
    String? date,
    String? month,
    String? clinicId,
    String? doctorId,
    String? specialty,
    String? consultationType,
    String? district,
  })? debugAdminVisitsCalendarOverride;

  /// Converts a raw date or ISO timestamp to `YYYY-MM-DD` in `Asia/Kolkata` (UTC+05:30).
  static String toAsiaKolkataYmd(dynamic rawDateOrTimestamp) {
    if (rawDateOrTimestamp == null) return '';
    if (rawDateOrTimestamp is DateTime) {
      final ist = rawDateOrTimestamp.isUtc
          ? rawDateOrTimestamp.add(const Duration(hours: 5, minutes: 30))
          : rawDateOrTimestamp;
      return '${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}';
    }
    final str = rawDateOrTimestamp.toString().trim();
    if (str.isEmpty) return '';
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(str)) return str;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}T00:00:00(?:\.000)?Z?$', caseSensitive: false).hasMatch(str)) {
      return str.substring(0, 10);
    }
    final parsed = DateTime.tryParse(str);
    if (parsed != null) {
      final ist = parsed.isUtc ? parsed.add(const Duration(hours: 5, minutes: 30)) : parsed;
      return '${ist.year.toString().padLeft(4, '0')}-${ist.month.toString().padLeft(2, '0')}-${ist.day.toString().padLeft(2, '0')}';
    }
    if (str.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(str)) {
      return str.substring(0, 10);
    }
    return '';
  }

  /// Fetch Doctor Visits Calendar & date-wise visit/referral aggregation (`GET /api/visits-calendar/doctor`)
  Future<Map<String, dynamic>> fetchDoctorVisitsCalendar({
    required String doctorId,
    String? date,
    String? month,
    String? consultationType,
    String? status,
    String? specialty,
    bool? referredOnly,
  }) async {
    if (debugDoctorVisitsCalendarOverride != null) {
      return debugDoctorVisitsCalendarOverride!(
        doctorId: doctorId,
        date: date,
        month: month,
        consultationType: consultationType,
        status: status,
        specialty: specialty,
        referredOnly: referredOnly,
      );
    }
    try {
      final qp = <String, String>{
        if (doctorId.trim().isNotEmpty) 'doctorId': doctorId.trim(),
        if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
        if (month != null && month.trim().isNotEmpty) 'month': month.trim(),
        if (consultationType != null && consultationType.trim().isNotEmpty && consultationType != 'All')
          'consultationType': consultationType.trim(),
        if (status != null && status.trim().isNotEmpty && status != 'All') 'status': status.trim(),
        if (specialty != null && specialty.trim().isNotEmpty && specialty != 'All') 'specialty': specialty.trim(),
        if (referredOnly == true) 'referredOnly': 'true',
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/visits-calendar/doctor')).replace(queryParameters: qp);
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      } else if (response.statusCode == 403 || response.statusCode == 401) {
        final decoded = jsonDecode(response.body);
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': decoded['message'] ?? 'Access Denied.',
        };
      }
    } catch (e) {
      debugPrint('fetchDoctorVisitsCalendar notice: $e');
    }
    return {'success': false};
  }

  /// Fetch Admin Global Visits Calendar & hospital/clinic breakdown (`GET /api/visits-calendar/admin`)
  Future<Map<String, dynamic>> fetchAdminGlobalVisitsCalendar({
    String? date,
    String? month,
    String? clinicId,
    String? doctorId,
    String? specialty,
    String? consultationType,
    String? district,
  }) async {
    if (debugAdminVisitsCalendarOverride != null) {
      return debugAdminVisitsCalendarOverride!(
        date: date,
        month: month,
        clinicId: clinicId,
        doctorId: doctorId,
        specialty: specialty,
        consultationType: consultationType,
        district: district,
      );
    }
    try {
      final qp = <String, String>{
        if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
        if (month != null && month.trim().isNotEmpty) 'month': month.trim(),
        if (clinicId != null && clinicId.trim().isNotEmpty && clinicId != 'All') 'clinicId': clinicId.trim(),
        if (doctorId != null && doctorId.trim().isNotEmpty && doctorId != 'All') 'doctorId': doctorId.trim(),
        if (specialty != null && specialty.trim().isNotEmpty && specialty != 'All') 'specialty': specialty.trim(),
        if (consultationType != null && consultationType.trim().isNotEmpty && consultationType != 'All')
          'consultationType': consultationType.trim(),
        if (district != null && district.trim().isNotEmpty && district != 'All') 'district': district.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/visits-calendar/admin')).replace(queryParameters: qp);
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      } else if (response.statusCode == 403 || response.statusCode == 401) {
        final decoded = jsonDecode(response.body);
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': decoded['message'] ?? 'Access Denied.',
        };
      }
    } catch (e) {
    debugPrint('fetchAdminGlobalVisitsCalendar notice: $e');
    }
    return {'success': false};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    String? date,
    String? month,
    String? doctorId,
    String? appointmentStatus,
    String? referralStatus,
    String? search,
    int page,
    int pageSize,
  })? debugDoctorActivityCalendarOverride;

  /// Fetch Admin Doctor Activity Calendar (`GET /api/v1/admin/doctor-activity-calendar`)
  Future<Map<String, dynamic>> fetchAdminDoctorActivityCalendar({
    String? date,
    String? month,
    String? doctorId,
    String? appointmentStatus,
    String? referralStatus,
    String? search,
    int page = 1,
    int pageSize = 25,
    http.Client? client,
  }) async {
    if (debugDoctorActivityCalendarOverride != null) {
      return debugDoctorActivityCalendarOverride!(
        date: date,
        month: month,
        doctorId: doctorId,
        appointmentStatus: appointmentStatus,
        referralStatus: referralStatus,
        search: search,
        page: page,
        pageSize: pageSize,
      );
    }
    try {
      final qp = <String, String>{
        if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
        if (month != null && month.trim().isNotEmpty) 'month': month.trim(),
        if (doctorId != null && doctorId.trim().isNotEmpty && doctorId != 'All')
          'doctorId': doctorId.trim(),
        if (appointmentStatus != null &&
            appointmentStatus.trim().isNotEmpty &&
            appointmentStatus != 'All')
          'appointmentStatus': appointmentStatus.trim(),
        if (referralStatus != null &&
            referralStatus.trim().isNotEmpty &&
            referralStatus != 'All')
          'referralStatus': referralStatus.trim(),
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        'page': page.toString(),
        'pageSize': pageSize.toString(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/doctor-activity-calendar'))
          .replace(queryParameters: qp);
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));

      if (response.statusCode >= 500) {
        throw Exception('Doctor Activity Calendar backend HTTP ${response.statusCode}');
      }

      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map<String, dynamic>) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': decoded['message'] ?? 'Unable to load Doctor Activity Calendar.',
        };
      }
    } catch (e) {
      debugPrint('fetchAdminDoctorActivityCalendar primary error: $e');
      return {
        'success': false,
        'message': 'Failed to load Doctor Activity Calendar. Please check your connection and try again.',
      };
    }
    return {
      'success': false,
      'message': 'Unable to load Doctor Activity Calendar.',
    };
  }

  // ===========================================================================
  // CLINIC MANAGEMENT SYSTEM APIs (Search, Clinic-wise Doctors, Associations, Profile)
  // ===========================================================================

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    String? search,
    int page,
    int pageSize,
  })? debugFetchClinicsSearchOverride;

  /// Fetch Clinics with dynamic search (Clinic Name, ID, City, State, Pincode, Address) & pagination (`GET /clinics`)
  Future<Map<String, dynamic>> fetchClinicsWithSearch({
    String? search,
    int page = 1,
    int pageSize = 25,
    http.Client? client,
  }) async {
    if (debugFetchClinicsSearchOverride != null) {
      return debugFetchClinicsSearchOverride!(
        search: search,
        page: page,
        pageSize: pageSize,
      );
    }
    try {
      final qp = <String, String>{
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        'page': page.toString(),
        'pageSize': pageSize.toString(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics')).replace(queryParameters: qp);
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 500) {
        throw Exception('Clinics backend HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map<String, dynamic>) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': decoded['message'] ?? 'Failed to fetch clinics.',
        };
      }
    } catch (e) {
      debugPrint('fetchClinicsWithSearch notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          final cRows = await sb.from('clinics').select('$_safeClinicsSelectColumns, users(city, state, pincode, phone, latitude, longitude)');
          final dRows = await sb.from('dentists').select('id, clinic_id');
          final countByClinic = <String, int>{};
          for (final d in (dRows as List)) {
            if (d is! Map) continue;
            if (d['is_deleted'] == true) continue;
            final cid = (d['clinic_id'] ?? '').toString().trim();
            if (cid.isNotEmpty) countByClinic[cid] = (countByClinic[cid] ?? 0) + 1;
          }

          final formatted = <Map<String, dynamic>>[];
          final kw = (search ?? '').trim().toLowerCase();
          for (final rawC in (cRows as List)) {
            if (rawC is! Map) continue;
            if (rawC['is_deleted'] == true) continue;
            final rawVer = (rawC['verification_status'] ?? '').toString().trim().toUpperCase();
            final isApproved = rawC['verified'] == true || rawVer == 'APPROVED' || rawVer == 'VERIFIED';
            if (!isApproved) continue;
            final cid = (rawC['id'] ?? '').toString();
            final uMap = rawC['users'] is Map ? Map<String, dynamic>.from(rawC['users'] as Map) : <String, dynamic>{};
            Map<String, dynamic> meta = {};
            if (uMap['device_token'] != null && uMap['device_token'].toString().startsWith('{')) {
              try {
                meta = Map<String, dynamic>.from(jsonDecode(uMap['device_token'].toString()) as Map);
              } catch (_) {}
            }
            final cName = _cleanField(rawC['clinic_name']);
            final cAddr = _cleanField(rawC['clinic_address'] ?? meta['clinicAddress'] ?? meta['address'] ?? rawC['location']);
            final cCity = _cleanField(rawC['city'] ?? uMap['city'] ?? meta['city']);
            final cState = _cleanField(rawC['state'] ?? uMap['state'] ?? meta['state']);
            final cPin = _cleanField(rawC['pincode'] ?? uMap['pincode'] ?? meta['pincode']);
            final cPhone = _cleanField(rawC['phone'] ?? uMap['phone'] ?? meta['phone']);
            final cLat = rawC['latitude'] ?? uMap['latitude'] ?? meta['latitude'];
            final cLng = rawC['longitude'] ?? uMap['longitude'] ?? meta['longitude'];

            if (kw.isNotEmpty) {
              final blob = '$cName $cid $cAddr $cCity $cState $cPin $cPhone'.toLowerCase();
              if (!blob.contains(kw)) continue;
            }
            formatted.add({
              'id': cid,
              'clinicName': cName,
              'clinicAddress': cAddr,
              'location': cAddr,
              'city': cCity,
              'state': cState,
              'pincode': cPin,
              'phone': cPhone,
              'latitude': cLat,
              'longitude': cLng,
              'verified': true,
              'verificationStatus': rawVer.isNotEmpty ? rawVer : 'APPROVED',
              'associatedDoctorsCount': countByClinic[cid] ?? 0,
            });
          }

          final total = formatted.length;
          final start = ((page - 1) * pageSize).clamp(0, total);
          final end = (start + pageSize).clamp(0, total);
          final paged = formatted.sublist(start, end);
          return {
            'success': true,
            'count': paged.length,
            'totalCount': total,
            'clinics': paged,
            'pagination': {
              'page': page,
              'pageSize': pageSize,
              'totalItems': total,
              'totalPages': total == 0 ? 0 : (total / pageSize).ceil(),
            },
          };
        } catch (sbErr) {
          debugPrint('fetchClinicsWithSearch Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to fetch clinics. Please try again.'};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    String? search,
    String? specialty,
    String? department,
    int page,
    int pageSize,
  })? debugFetchClinicDoctorsFilteredOverride;

  /// Fetch clinic-wise associated doctors with dynamic search, specialization & department filters (`GET /clinics/:clinicId/doctors`)
  Future<Map<String, dynamic>> fetchClinicDoctorsFiltered({
    required String clinicId,
    String? search,
    String? specialty,
    String? department,
    int page = 1,
    int pageSize = 25,
    http.Client? client,
  }) async {
    if (debugFetchClinicDoctorsFilteredOverride != null) {
      return debugFetchClinicDoctorsFilteredOverride!(
        clinicId: clinicId,
        search: search,
        specialty: specialty,
        department: department,
        page: page,
        pageSize: pageSize,
      );
    }
    try {
      final qp = <String, String>{
        'includeUnavailable': 'true',
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (specialty != null && specialty.trim().isNotEmpty && specialty != 'All')
          'specialty': specialty.trim(),
        if (department != null && department.trim().isNotEmpty && department != 'All')
          'department': department.trim(),
        'page': page.toString(),
        'pageSize': pageSize.toString(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId/doctors'))
          .replace(queryParameters: qp);
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 500) {
        throw Exception('Clinic doctors backend HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (response.statusCode == 200 && decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map<String, dynamic>) {
        return {
          'success': false,
          'statusCode': response.statusCode,
          'message': decoded['message'] ?? 'Failed to fetch clinic doctors.',
        };
      }
    } catch (e) {
      debugPrint('fetchClinicDoctorsFiltered notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          final junctionIds = <String>{};
          try {
            final jRows = await sb.from('clinic_doctors').select('doctor_id').eq('clinic_id', clinicId);
            for (final j in (jRows as List)) {
              final docId = (j['doctor_id'] ?? '').toString().trim();
              if (docId.isNotEmpty) junctionIds.add(docId);
            }
          } catch (_) {}
          final allDocRows = await sb
              .from('dentists')
              .select('$_safeDentistsSelectColumns, users(id, name, phone, email, status), clinics(clinic_name)');
          final rows = (allDocRows as List).where((rawD) {
            if (rawD is! Map) return false;
            final did = (rawD['id'] ?? '').toString().trim();
            final uid = (rawD['user_id'] ?? '').toString().trim();
            return (rawD['clinic_id'] ?? '').toString().trim() == clinicId ||
                junctionIds.contains(did) ||
                (uid.isNotEmpty && junctionIds.contains(uid));
          }).toList();
          final kw = (search ?? '').trim().toLowerCase();
          final specFilter = (specialty ?? '').trim().toLowerCase();
          final deptFilter = (department ?? '').trim().toLowerCase();
          final list = <Map<String, dynamic>>[];

          for (final rawD in rows) {
            if (rawD is! Map) continue;
            final uMap = rawD['users'] is Map ? Map<String, dynamic>.from(rawD['users'] as Map) : <String, dynamic>{};
            final cMap = rawD['clinics'] is Map ? Map<String, dynamic>.from(rawD['clinics'] as Map) : <String, dynamic>{};
            final dId = (rawD['id'] ?? '').toString();
            final composedParts = [
              _cleanField(rawD['first_name'] ?? rawD['firstName'] ?? uMap['first_name'] ?? uMap['firstName']),
              _cleanField(rawD['middle_name'] ?? rawD['middleName'] ?? uMap['middle_name'] ?? uMap['middleName']),
              _cleanField(rawD['last_name'] ?? rawD['lastName'] ?? uMap['last_name'] ?? uMap['lastName']),
            ].where((p) => p.isNotEmpty).join(' ').trim();
            final rawFullName = _cleanField(
              uMap['full_name'] ??
                  uMap['fullName'] ??
                  rawD['full_name'] ??
                  rawD['fullName'] ??
                  (composedParts.isNotEmpty ? composedParts : null) ??
                  uMap['name'] ??
                  rawD['name'],
            );
            final dName = rawFullName.isNotEmpty
                ? (RegExp(r'^dr\.?\s+', caseSensitive: false).hasMatch(rawFullName)
                    ? rawFullName
                    : 'Dr. $rawFullName')
                : 'Doctor';
            final dSpec = _cleanField(rawD['speciality'] ?? rawD['specialty']);
            final dDept = _cleanField(rawD['department']);
            final dPhone = _cleanField(uMap['phone']);
            final cName = _cleanField(rawD['clinic_name'] ?? cMap['clinic_name']);

            if (specFilter.isNotEmpty && specFilter != 'all' && dSpec.toLowerCase() != specFilter) continue;
            if (deptFilter.isNotEmpty && deptFilter != 'all' && dDept.toLowerCase() != deptFilter) continue;
            if (kw.isNotEmpty) {
              final blob = '$dName $dId $dSpec $dDept $dPhone'.toLowerCase();
              if (!blob.contains(kw)) continue;
            }
            list.add({
              'id': dId,
              'userId': (rawD['user_id'] ?? uMap['id'] ?? '').toString(),
              'name': dName.isNotEmpty ? dName : 'Doctor',
              'specialty': dSpec.isNotEmpty ? dSpec : 'General Medicine',
              'speciality': dSpec.isNotEmpty ? dSpec : 'General Medicine',
              'department': dDept,
              'phone': dPhone,
              'clinicId': clinicId,
              'clinicName': cName,
              'status': _cleanField(rawD['availability_status']).isNotEmpty
                  ? _cleanField(rawD['availability_status'])
                  : 'Available',
              'profilePhoto': uMap['biometric_token'],
            });
          }
          return {
            'success': true,
            'count': list.length,
            'totalCount': list.length,
            'doctors': list,
            'dentists': list,
          };
        } catch (sbErr) {
          debugPrint('fetchClinicDoctorsFiltered Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to load associated doctors.'};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required List<String> doctorIds,
    String? clinicName,
  })? debugAssociateDoctorsToClinicOverride;

  /// Associate one or multiple existing registered doctors with a clinic (`POST /clinics/:clinicId/doctors/associate`)
  Future<Map<String, dynamic>> associateDoctorsToClinic({
    required String clinicId,
    required List<String> doctorIds,
    String? clinicName,
    http.Client? client,
  }) async {
    if (debugAssociateDoctorsToClinicOverride != null) {
      return debugAssociateDoctorsToClinicOverride!(
        clinicId: clinicId,
        doctorIds: doctorIds,
        clinicName: clinicName,
      );
    }
    final cleanIds = doctorIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (cleanIds.isEmpty) {
      return {'success': false, 'message': 'Please select at least one doctor.'};
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId/doctors/associate'));
      final body = jsonEncode({
        if (cleanIds.length == 1) 'doctorId': cleanIds.first,
        'doctorIds': cleanIds,
        if (clinicName != null && clinicName.trim().isNotEmpty) 'clinicName': clinicName.trim(),
      });
      final response = await (client != null
              ? client.post(uri, headers: _headersWithUser(), body: body)
              : http.post(uri, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 500) {
        throw Exception('Associate doctors backend HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return {
          ...decoded,
          'statusCode': response.statusCode,
        };
      }
    } catch (e) {
      debugPrint('associateDoctorsToClinic notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          for (final dId in cleanIds) {
            try {
              await sb.from('dentists').update({
                'clinic_id': clinicId,
                if (clinicName != null && clinicName.trim().isNotEmpty) 'clinic_name': clinicName.trim(),
              }).eq('id', dId);
            } catch (_) {
              await sb.from('dentists').update({'clinic_id': clinicId}).eq('id', dId);
            }
          }
          return {
            'success': true,
            'statusCode': 200,
            'message': '${cleanIds.length} doctor(s) associated with clinic successfully.',
            'associatedDoctorIds': cleanIds,
          };
        } catch (sbErr) {
          debugPrint('associateDoctorsToClinic Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to associate selected doctors with this clinic.'};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required String doctorId,
  })? debugRemoveDoctorAssociationOverride;

  /// Remove a doctor's association from a clinic without deleting the doctor account (`DELETE /clinics/:clinicId/doctors/:doctorId`)
  Future<Map<String, dynamic>> removeDoctorAssociationFromClinic({
    required String clinicId,
    required String doctorId,
    http.Client? client,
  }) async {
    if (debugRemoveDoctorAssociationOverride != null) {
      return debugRemoveDoctorAssociationOverride!(
        clinicId: clinicId,
        doctorId: doctorId,
      );
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId/doctors/$doctorId'));
      final response = await (client != null
              ? client.delete(uri, headers: _headersWithUser())
              : http.delete(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 500) {
        throw Exception('Remove doctor association backend HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return {
          ...decoded,
          'statusCode': response.statusCode,
        };
      }
    } catch (e) {
      debugPrint('removeDoctorAssociationFromClinic notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          await sb.from('dentists').update({'clinic_id': null}).eq('id', doctorId);
          return {
            'success': true,
            'statusCode': 200,
            'message': 'Doctor association removed from clinic.',
          };
        } catch (sbErr) {
          debugPrint('removeDoctorAssociationFromClinic Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to remove doctor association.'};
  }

  /// India-wide Google Places Autocomplete proxy (`GET /locations/autocomplete?input=...`)
  /// Restricted strictly to India (`IN`) on the backend — never exposes API keys on the client.
  Future<List<Map<String, dynamic>>> searchIndiaLocations({
    required String query,
    String? sessionToken,
    http.Client? client,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.length < 2) return const [];
    try {
      final baseUri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/locations/autocomplete'));
      final uri = baseUri.replace(queryParameters: {
        'input': cleanQuery,
        if (sessionToken != null && sessionToken.trim().isNotEmpty) 'sessionToken': sessionToken.trim(),
      });
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['predictions'] is List) {
          return (decoded['predictions'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
      debugPrint('⚠️ India location autocomplete HTTP ${response.statusCode}');
      return const [];
    } catch (e) {
      debugPrint('⚠️ India location autocomplete error: $e');
      return const [];
    }
  }

  /// Fetch full Indian place details (complete address, city, district, state, pincode, country, lat/lng, Place ID).
  Future<Map<String, dynamic>?> getIndiaPlaceDetails({
    required String placeId,
    String? sessionToken,
    http.Client? client,
  }) async {
    final cleanId = placeId.trim();
    if (cleanId.isEmpty) return null;
    try {
      final baseUri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/locations/place-details'));
      final uri = baseUri.replace(queryParameters: {
        'placeId': cleanId,
        if (sessionToken != null && sessionToken.trim().isNotEmpty) 'sessionToken': sessionToken.trim(),
      });
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['place'] is Map) {
          return Map<String, dynamic>.from(decoded['place'] as Map);
        }
      }
      return null;
    } catch (e) {
      debugPrint('⚠️ India place details error: $e');
      return null;
    }
  }

  /// Reverse-geocode an adjusted map pin anywhere in India into full structured address + Place ID.
  Future<Map<String, dynamic>?> reverseGeocodeLocation({
    required double latitude,
    required double longitude,
    http.Client? client,
  }) async {
    try {
      final baseUri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/locations/reverse-geocode'));
      final uri = baseUri.replace(queryParameters: {
        'lat': latitude.toStringAsFixed(6),
        'lng': longitude.toStringAsFixed(6),
      });
      final response = await (client != null
              ? client.get(uri, headers: _headersWithUser())
              : http.get(uri, headers: _headersWithUser()))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['place'] is Map) {
          return Map<String, dynamic>.from(decoded['place'] as Map);
        }
      }
      return null;
    } catch (e) {
      debugPrint('⚠️ Reverse geocode error: $e');
      return null;
    }
  }

  /// Update structured clinic profile details & coordinates (`PUT /clinics/:clinicId`)
  Future<Map<String, dynamic>> updateClinicProfileDetails({
    required String clinicId,
    String? clinicName,
    String? clinicAddress,
    String? city,
    String? district,
    String? state,
    String? pincode,
    String? country,
    double? latitude,
    double? longitude,
    String? placeId,
    bool clearLocation = false,
    http.Client? client,
  }) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId'));
      final body = jsonEncode({
        if (clinicName != null && clinicName.trim().isNotEmpty) 'clinicName': clinicName.trim(),
        if (clinicAddress != null) 'clinicAddress': clinicAddress.trim(),
        if (clinicAddress != null) 'location': clinicAddress.trim(),
        if (city != null) 'city': city.trim(),
        if (district != null) 'district': district.trim(),
        if (state != null) 'state': state.trim(),
        if (pincode != null) 'pincode': pincode.trim(),
        if (country != null && country.trim().isNotEmpty) 'country': country.trim(),
        if (clearLocation) 'clearLocation': true,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (placeId != null) 'placeId': placeId.trim(),
        if (placeId != null) 'place_id': placeId.trim(),
        if (placeId != null && ClinicDirectionsHelper.isGoogleMapsUrl(placeId))
          'mapsUrl': placeId.trim(),
      });
      final response = await (client != null
              ? client.put(uri, headers: _headersWithUser(), body: body)
              : http.put(uri, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode >= 500) {
        throw Exception('Update clinic profile backend HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (e) {
      debugPrint('updateClinicProfileDetails notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          try {
            await sb.from('clinics').update({
              if (clinicName != null && clinicName.trim().isNotEmpty) 'clinic_name': clinicName.trim(),
              if (clinicAddress != null) 'location': clinicAddress.trim(),
              if (clinicAddress != null) 'clinic_address': clinicAddress.trim(),
              if (city != null) 'city': city.trim(),
              if (state != null) 'state': state.trim(),
              if (pincode != null) 'pincode': pincode.trim(),
              if (latitude != null) 'latitude': latitude,
              if (longitude != null) 'longitude': longitude,
            }).eq('id', clinicId);
          } catch (_) {
            await sb.from('clinics').update({
              if (clinicName != null && clinicName.trim().isNotEmpty) 'clinic_name': clinicName.trim(),
              if (clinicAddress != null) 'location': clinicAddress.trim(),
            }).eq('id', clinicId);
          }
          return {
            'success': true,
            'message': 'Clinic profile updated successfully.',
          };
        } catch (sbErr) {
          debugPrint('updateClinicProfileDetails Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to update clinic profile details.'};
  }

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String clinicId,
    required String clinicName,
    required String name,
    required String phone,
    String? email,
    required String specialty,
    required String qualification,
    required int experienceYears,
    required String licenseNumber,
    String? city,
    String? state,
    String? pincode,
    String? clinicAddress,
    double? latitude,
    double? longitude,
    List<String>? languages,
    String? profilePhoto,
  })? debugRegisterClinicDoctorOverride;

  /// Option 2 in Clinic Dashboard -> Add Doctors:
  /// Register a brand-new doctor account and automatically associate them with [clinicId].
  /// Never creates duplicate doctor accounts: if [phone] already belongs to a registered doctor,
  /// returns `code: 'MOBILE_ALREADY_REGISTERED'` with `existingDoctor` details so the clinic can attach
  /// the existing account instead.
  Future<Map<String, dynamic>> registerNewDoctorForClinic({
    required String clinicId,
    required String clinicName,
    required String name,
    required String phone,
    String? email,
    required String specialty,
    required String qualification,
    required int experienceYears,
    required String licenseNumber,
    String? city,
    String? state,
    String? pincode,
    String? clinicAddress,
    double? latitude,
    double? longitude,
    List<String>? languages,
    String? profilePhoto,
    http.Client? client,
  }) async {
    if (debugRegisterClinicDoctorOverride != null) {
      return debugRegisterClinicDoctorOverride!(
        clinicId: clinicId,
        clinicName: clinicName,
        name: name,
        phone: phone,
        email: email,
        specialty: specialty,
        qualification: qualification,
        experienceYears: experienceYears,
        licenseNumber: licenseNumber,
        city: city,
        state: state,
        pincode: pincode,
        clinicAddress: clinicAddress,
        latitude: latitude,
        longitude: longitude,
        languages: languages,
        profilePhoto: profilePhoto,
      );
    }

    final rawDigits = phone.trim().replaceAll(RegExp(r'[^0-9]'), '');
    final cleanPhone = (rawDigits.length == 12 && rawDigits.startsWith('91'))
        ? rawDigits.substring(2)
        : ((rawDigits.length == 11 && rawDigits.startsWith('0'))
            ? rawDigits.substring(1)
            : rawDigits);
    if (cleanPhone.length != 10) {
      return {
        'success': false,
        'message': 'Please enter a valid 10-digit mobile number.',
      };
    }

    final effectiveLangs = (languages != null && languages.isNotEmpty)
        ? languages
        : const <String>['English'];

    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/clinics/$clinicId/doctors'));
      final body = jsonEncode({
        'name': name.trim(),
        'phone': cleanPhone,
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
        'specialty': specialty.trim(),
        'qualification': qualification.trim(),
        'experienceYears': experienceYears,
        'licenseNumber': licenseNumber.trim(),
        'clinicId': clinicId.trim(),
        'clinicName': clinicName.trim(),
        if (clinicAddress != null && clinicAddress.trim().isNotEmpty) 'clinicAddress': clinicAddress.trim(),
        if (city != null && city.trim().isNotEmpty) 'city': city.trim(),
        if (state != null && state.trim().isNotEmpty) 'state': state.trim(),
        if (pincode != null && pincode.trim().isNotEmpty) 'pincode': pincode.trim(),
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        'languages': effectiveLangs,
        if (profilePhoto != null && profilePhoto.trim().isNotEmpty) 'profilePhoto': profilePhoto.trim(),
        'rejectExistingAccount': true,
      });

      final response = await (client != null
              ? client.post(uri, headers: _headersWithUser(), body: body)
              : http.post(uri, headers: _headersWithUser(), body: body))
          .timeout(const Duration(seconds: 35));

      if (response.statusCode >= 500) {
        throw Exception('Register clinic doctor backend HTTP ${response.statusCode}');
      }

      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        if ((response.statusCode == 201 || response.statusCode == 200) && decoded['success'] == true) {
          return {
            ...decoded,
            'statusCode': response.statusCode,
          };
        }
        return {
          'success': false,
          'statusCode': response.statusCode,
          if (decoded['code'] != null) 'code': decoded['code'].toString(),
          if (decoded['existingDoctor'] != null) 'existingDoctor': decoded['existingDoctor'],
          if (decoded['alreadyInThisClinic'] != null) 'alreadyInThisClinic': decoded['alreadyInThisClinic'] == true,
          'message': decoded['message'] ?? 'Unable to register doctor.',
        };
      }
    } catch (e) {
      debugPrint('registerNewDoctorForClinic notice ($e), attempting 24/7 Supabase fallback...');
      final sb = SupabaseService.safeClient;
      if (sb != null) {
        try {
          final existingUser = await _findSupabaseUserByIdentifier(phone, cleanPhone);
          if (existingUser != null) {
            Map<String, dynamic>? existingDocRow;
            try {
              existingDocRow = await sb
                  .from('dentists')
                  .select(_safeDentistsSelectColumns)
                  .eq('user_id', existingUser['id'])
                  .limit(1)
                  .maybeSingle();
            } catch (_) {}
            final existingDocId = (existingDocRow?['id'] ?? existingUser['id']).toString();
            final existingClinicId = (existingDocRow?['clinic_id'] ?? '').toString().trim();
            final alreadyInThis = existingClinicId.isNotEmpty && existingClinicId == clinicId.trim();
            return {
              'success': false,
              'statusCode': 409,
              'code': 'MOBILE_ALREADY_REGISTERED',
              'alreadyInThisClinic': alreadyInThis,
              'existingDoctor': {
                'id': existingDocId,
                'userId': existingUser['id'].toString(),
                'name': (existingUser['name'] ?? 'Doctor').toString(),
                'phone': (existingUser['phone'] ?? cleanPhone).toString(),
                'email': (existingUser['email'] ?? '').toString(),
                'specialty': (existingDocRow?['speciality'] ?? specialty).toString(),
                'qualification': (existingDocRow?['qualifications'] ?? qualification).toString(),
                'experienceYears': existingDocRow?['experience_years'] ?? experienceYears,
                'clinicId': existingClinicId,
              },
              'message': alreadyInThis
                  ? 'This doctor ($cleanPhone) is already registered and associated with $clinicName.'
                  : 'A registered doctor account already exists for mobile number $cleanPhone. You can attach the existing account to $clinicName instead of creating a duplicate.',
            };
          }

          final regRes = await registerUser(
            name: name.trim().startsWith('Dr.') ? name.trim() : 'Dr. ${name.trim()}',
            phone: cleanPhone,
            email: email,
            role: 'Dentist',
            specialty: specialty.trim(),
            qualification: qualification.trim(),
            experienceYears: experienceYears,
            licenseNumber: licenseNumber.trim(),
            clinicId: clinicId.trim(),
            clinicName: clinicName.trim(),
            clinicAddress: clinicAddress,
            city: city,
            state: state,
            pincode: pincode,
            latitude: latitude,
            longitude: longitude,
            languages: effectiveLangs,
            profilePhoto: profilePhoto,
          );
          if (regRes['success'] == true) {
            final regData = regRes['data'] is Map ? Map<String, dynamic>.from(regRes['data'] as Map) : <String, dynamic>{};
            final regUser = regData['user'] is Map ? Map<String, dynamic>.from(regData['user'] as Map) : <String, dynamic>{};
            final newDocId = (regUser['dentistId'] ?? regUser['id'] ?? '').toString();
            return {
              'success': true,
              'statusCode': 201,
              'message': 'Doctor registered and associated with $clinicName.',
              'doctor': {
                'id': newDocId,
                'userId': (regUser['id'] ?? newDocId).toString(),
                'name': (regUser['name'] ?? name).toString(),
                'phone': cleanPhone,
                'email': (regUser['email'] ?? email ?? '').toString(),
                'specialty': specialty.trim(),
                'qualification': qualification.trim(),
                'experience_years': experienceYears,
                'license_number': licenseNumber.trim(),
                'clinic_id': clinicId.trim(),
                'clinicName': clinicName.trim(),
                'city': city ?? '',
                'state': state ?? '',
                'pincode': pincode ?? '',
                'languages': effectiveLangs,
                'profilePhoto': profilePhoto,
              },
            };
          }
          return regRes;
        } catch (sbErr) {
          debugPrint('registerNewDoctorForClinic Supabase fallback error: $sbErr');
        }
      }
    }
    return {'success': false, 'message': 'Unable to register doctor. Please try again.'};
  }

  /// Test override hook for Admin Requests & Referrals Calendar View widget tests.
  static Future<Map<String, dynamic>> Function({
    required String date,
    required String month,
    String? search,
    String? requestStatus,
    String? requestType,
    String? referralStatus,
    int page,
    int pageSize,
  })? debugRequestsReferralsCalendarOverride;

  static String _normalizeCalendarYmdIst(dynamic rawValue) {
    if (rawValue == null) return '';
    final str = rawValue.toString().trim();
    if (str.isEmpty) return '';
    final ymdMatch = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(str);
    if (ymdMatch != null) return str;
    final parsed = DateTime.tryParse(str);
    if (parsed == null) {
      if (str.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(str)) {
        return str.substring(0, 10);
      }
      return '';
    }
    final ist = parsed.toUtc().add(const Duration(hours: 5, minutes: 30));
    final m = ist.month.toString().padLeft(2, '0');
    final d = ist.day.toString().padLeft(2, '0');
    return '${ist.year}-$m-$d';
  }

  static String _normalizeRequestBucket(dynamic rawStatus) {
    final s = (rawStatus ?? '').toString().trim().toLowerCase();
    if (s.isEmpty) return 'Pending';
    if (s.contains('reject') || s.contains('cancel') || s.contains('declin')) {
      return 'Rejected';
    }
    if (s.contains('approv') ||
        s.contains('assign') ||
        s.contains('confirm') ||
        s.contains('complet') ||
        s.contains('accept') ||
        s.contains('resolv')) {
      return 'Approved';
    }
    return 'Pending';
  }

  static String _normalizeReferralBucket(dynamic rawStatus) {
    final s = (rawStatus ?? '').toString().trim().toLowerCase();
    if (s.isEmpty) return 'Pending';
    if (s.contains('complet') || s.contains('visited') || s.contains('checked')) {
      return 'Completed';
    }
    if (s.contains('accept') ||
        s.contains('approv') ||
        s.contains('confirm') ||
        s.contains('assign')) {
      return 'Accepted';
    }
    if (s.contains('reject') || s.contains('cancel') || s.contains('declin')) {
      return 'Rejected';
    }
    return 'Pending';
  }

  /// Fetches the Admin Requests & Referrals Calendar View payload for a month and selected date.
  /// Includes a 24/7 direct Supabase Cloud fallback so the calendar remains online if Render sleeps.
  Future<Map<String, dynamic>> fetchAdminRequestsReferralsCalendar({
    required String date,
    required String month,
    String? search,
    String? requestStatus,
    String? requestType,
    String? referralStatus,
    int page = 1,
    int pageSize = 20,
  }) async {
    final override = debugRequestsReferralsCalendarOverride;
    if (override != null) {
      return override(
        date: date,
        month: month,
        search: search,
        requestStatus: requestStatus,
        requestType: requestType,
        referralStatus: referralStatus,
        page: page,
        pageSize: pageSize,
      );
    }

    try {
      final queryParams = <String, String>{
        'date': date,
        'month': month,
        'timezone': 'Asia/Kolkata',
        'page': page.toString(),
        'pageSize': pageSize.toString(),
      };
      if (search != null && search.trim().isNotEmpty) {
        queryParams['search'] = search.trim();
      }
      if (requestStatus != null &&
          requestStatus.trim().isNotEmpty &&
          requestStatus.trim().toLowerCase() != 'all') {
        queryParams['requestStatus'] = requestStatus.trim();
      }
      if (requestType != null &&
          requestType.trim().isNotEmpty &&
          requestType.trim().toLowerCase() != 'all') {
        queryParams['requestType'] = requestType.trim();
      }
      if (referralStatus != null &&
          referralStatus.trim().isNotEmpty &&
          referralStatus.trim().toLowerCase() != 'all') {
        queryParams['referralStatus'] = referralStatus.trim();
      }

      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/requests-referrals-calendar'))
          .replace(queryParameters: queryParams);
      final response = await http
          .get(uri, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic> && decoded['success'] == true) {
          return decoded;
        }
      }
    } catch (e) {
      debugPrint('fetchAdminRequestsReferralsCalendar API warning: $e');
    }

    // 24/7 Direct Supabase Cloud Fallback
    final sb = SupabaseService.safeClient;
    if (sb != null) {
      try {
        final reqRowsRaw = await sb
            .from('patient_problem_requests')
            .select()
            .order('created_at', ascending: false);
        final refRowsRaw = await sb
            .from('referrals')
            .select()
            .order('created_at', ascending: false);

        final reqRows = List<Map<String, dynamic>>.from(reqRowsRaw as List);
        final refRows = List<Map<String, dynamic>>.from(refRowsRaw as List);

        final Map<String, Map<String, String>> patientLookup = {};
        try {
          final allPids = <String>{
            ...reqRows.map((r) => (r['patient_id'] ?? '').toString().trim()),
            ...refRows.map((r) => (r['referred_patient_id'] ?? r['patient_id'] ?? '').toString().trim()),
          }..removeWhere((id) => id.isEmpty);
          if (allPids.isNotEmpty) {
            final pRows = await sb
                .from('users')
                .select('id, name, phone')
                .inFilter('id', allPids.toList());
            for (final u in (pRows as List)) {
              if (u is! Map) continue;
              final uid = (u['id'] ?? '').toString().trim();
              if (uid.isNotEmpty) {
                patientLookup[uid] = {
                  'name': (u['name'] ?? '').toString().trim(),
                  'phone': (u['phone'] ?? '').toString().trim(),
                };
              }
            }
          }
        } catch (_) {}

        for (final r in reqRows) {
          final pid = (r['patient_id'] ?? '').toString().trim();
          final resolved = patientLookup[pid];
          if (resolved != null) {
            final cur = (r['patient_name'] ?? '').toString().trim();
            if ((cur.isEmpty || cur.toLowerCase() == 'patient') &&
                (resolved['name'] ?? '').isNotEmpty &&
                resolved['name']!.toLowerCase() != 'patient') {
              r['patient_name'] = resolved['name'];
            }
            if ((r['patient_mobile'] ?? '').toString().trim().isEmpty &&
                (resolved['phone'] ?? '').isNotEmpty) {
              r['patient_mobile'] = resolved['phone'];
            }
          }
        }

        final ymParts = month.split('-');
        final yearNum = ymParts.length == 2 ? (int.tryParse(ymParts[0]) ?? DateTime.now().year) : DateTime.now().year;
        final monthNum = ymParts.length == 2 ? (int.tryParse(ymParts[1]) ?? DateTime.now().month) : DateTime.now().month;
        final daysInMonth = DateTime(yearNum, monthNum + 1, 0).day;

        final Map<String, Map<String, dynamic>> monthlyCalendar = {};
        for (int d = 1; d <= daysInMonth; d++) {
          final ymd = '$yearNum-${monthNum.toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
          monthlyCalendar[ymd] = {
            'date': ymd,
            'requestsCount': 0,
            'referralsCount': 0,
            'totalActivityCount': 0,
          };
        }

        final Set<String> seenReqs = {};
        final List<Map<String, dynamic>> selectedDateRequests = [];
        final Set<String> requestTypeSet = {};

        for (final row in reqRows) {
          final id = (row['id'] ?? '').toString().trim();
          if (id.isEmpty || seenReqs.contains(id)) continue;
          seenReqs.add(id);

          final rawCreated = row['created_at'] ?? row['submitted_at'];
          final ymd = _normalizeCalendarYmdIst(rawCreated);
          if (ymd.isEmpty) continue;

          final bucket = _normalizeRequestBucket(row['status']);
          final reqType = (row['problem_category'] ?? row['consultation_type'] ?? 'General Consultation').toString().trim();
          if (reqType.isNotEmpty) requestTypeSet.add(reqType);

          if (monthlyCalendar.containsKey(ymd)) {
            final cell = monthlyCalendar[ymd]!;
            cell['requestsCount'] = (cell['requestsCount'] as int) + 1;
            cell['totalActivityCount'] = (cell['totalActivityCount'] as int) + 1;
          }

          if (ymd == date) {
            selectedDateRequests.add({
              'id': id,
              'requestId': id,
              'patientName': (row['patient_name'] ?? 'Patient').toString(),
              'patientMobile': (row['patient_mobile'] ?? '').toString(),
              'doctorName': (row['assigned_doctor_name'] ?? 'Unassigned').toString(),
              'doctorSpecialty': (row['assigned_doctor_specialty'] ?? '').toString(),
              'doctorClinic': (row['assigned_doctor_clinic'] ?? '').toString(),
              'requestType': reqType,
              'symptoms': (row['symptoms'] ?? '').toString(),
              'duration': (row['duration'] ?? '').toString(),
              'severity': (row['severity'] ?? 'Normal').toString(),
              'requestDate': ymd,
              'requestDateTime': (rawCreated ?? '').toString(),
              'requestTimeFormatted': '',
              'rawStatus': (row['status'] ?? 'Pending Admin Review').toString(),
              'status': bucket,
              'city': (row['city'] ?? '').toString(),
              'state': (row['state'] ?? '').toString(),
              'pincode': (row['pincode'] ?? '').toString(),
            });
          }
        }

        final Set<String> seenRefs = {};
        final List<Map<String, dynamic>> selectedDateReferrals = [];

        for (final row in refRows) {
          final id = (row['id'] ?? '').toString().trim();
          if (id.isEmpty || seenRefs.contains(id)) continue;
          seenRefs.add(id);

          final rawCreated = row['referral_date'] ?? row['created_at'];
          final ymd = _normalizeCalendarYmdIst(rawCreated);
          if (ymd.isEmpty) continue;

          final bucket = _normalizeReferralBucket(row['status']);
          if (monthlyCalendar.containsKey(ymd)) {
            final cell = monthlyCalendar[ymd]!;
            cell['referralsCount'] = (cell['referralsCount'] as int) + 1;
            cell['totalActivityCount'] = (cell['totalActivityCount'] as int) + 1;
          }

          if (ymd == date) {
            selectedDateReferrals.add({
              'id': id,
              'referralId': id,
              'patientName': (row['referred_patient_name'] ?? row['patient_name'] ?? 'Patient').toString(),
              'patientMobile': (row['referred_patient_mobile'] ?? '').toString(),
              'patientCity': (row['referred_patient_city'] ?? '').toString(),
              'referringDoctorName': (row['referrer_name'] ?? 'Self / Direct').toString(),
              'referredDoctorName': (row['doctor_name'] ?? 'Unassigned').toString(),
              'referredDoctorSpecialty': (row['doctor_specialty'] ?? row['target_specialty'] ?? '').toString(),
              'referredDoctorClinic': (row['doctor_clinic_name'] ?? '').toString(),
              'clinicalComplaint': (row['clinical_complaint'] ?? row['reason'] ?? '').toString(),
              'notes': (row['notes'] ?? '').toString(),
              'urgency': (row['urgency'] ?? 'Routine').toString(),
              'referralDate': ymd,
              'referralDateTime': (rawCreated ?? '').toString(),
              'referralTimeFormatted': '',
              'rawStatus': (row['status'] ?? 'Pending').toString(),
              'status': bucket,
            });
          }
        }

        final dailySummary = {
          'totalRequests': selectedDateRequests.length,
          'pendingRequests': selectedDateRequests.where((r) => r['status'] == 'Pending').length,
          'approvedRequests': selectedDateRequests.where((r) => r['status'] == 'Approved').length,
          'rejectedRequests': selectedDateRequests.where((r) => r['status'] == 'Rejected').length,
          'totalReferrals': selectedDateReferrals.length,
          'pendingReferrals': selectedDateReferrals.where((r) => r['status'] == 'Pending').length,
          'acceptedReferrals': selectedDateReferrals.where((r) => r['status'] == 'Accepted').length,
          'completedReferrals': selectedDateReferrals.where((r) => r['status'] == 'Completed').length,
          'rejectedReferrals': selectedDateReferrals.where((r) => r['status'] == 'Rejected').length,
        };

        final searchLower = (search ?? '').trim().toLowerCase();
        final reqStatusFilter = (requestStatus ?? 'All').trim().toLowerCase();
        final reqTypeFilter = (requestType ?? 'All').trim().toLowerCase();
        final refStatusFilter = (referralStatus ?? 'All').trim().toLowerCase();

        final filteredReqs = selectedDateRequests.where((req) {
          if (reqStatusFilter != 'all' && reqStatusFilter.isNotEmpty) {
            if (req['status'].toString().toLowerCase() != reqStatusFilter &&
                req['rawStatus'].toString().toLowerCase() != reqStatusFilter) {
              return false;
            }
          }
          if (reqTypeFilter != 'all' && reqTypeFilter.isNotEmpty) {
            if (req['requestType'].toString().toLowerCase() != reqTypeFilter) {
              return false;
            }
          }
          if (searchLower.isNotEmpty) {
            final hay = '${req['requestId']} ${req['patientName']} ${req['doctorName']} ${req['requestType']} ${req['symptoms']}'.toLowerCase();
            if (!hay.contains(searchLower)) return false;
          }
          return true;
        }).toList();

        final filteredRefs = selectedDateReferrals.where((ref) {
          if (refStatusFilter != 'all' && refStatusFilter.isNotEmpty) {
            if (ref['status'].toString().toLowerCase() != refStatusFilter &&
                ref['rawStatus'].toString().toLowerCase() != refStatusFilter) {
              return false;
            }
          }
          if (searchLower.isNotEmpty) {
            final hay = '${ref['referralId']} ${ref['patientName']} ${ref['referringDoctorName']} ${ref['referredDoctorName']} ${ref['clinicalComplaint']}'.toLowerCase();
            if (!hay.contains(searchLower)) return false;
          }
          return true;
        }).toList();

        final sortedTypes = requestTypeSet.toList()..sort();

        return {
          'success': true,
          'selectedDate': date,
          'month': month,
          'timezone': 'Asia/Kolkata',
          'monthlyCalendar': monthlyCalendar,
          'dailySummary': dailySummary,
          'filterOptions': {
            'requestStatuses': ['All', 'Pending', 'Approved', 'Rejected'],
            'requestTypes': ['All', ...sortedTypes],
            'referralStatuses': ['All', 'Pending', 'Accepted', 'Completed', 'Rejected'],
          },
          'requests': filteredReqs,
          'referrals': filteredRefs,
          'pagination': {
            'page': page,
            'pageSize': pageSize,
            'totalRequestsFiltered': filteredReqs.length,
            'totalReferralsFiltered': filteredRefs.length,
            'totalRequestPages': 1,
            'totalReferralPages': 1,
          },
        };
      } catch (sbErr) {
        debugPrint('fetchAdminRequestsReferralsCalendar Supabase fallback error: $sbErr');
      }
    }

    return {
      'success': false,
      'message': 'Unable to load Requests & Referrals Calendar data.',
    };
  }

  // ───────────────────────────────────────────────────────────────────────────
  // DOCTOR & CLINIC CERTIFICATE VERIFICATION WITH ADMIN APPROVAL
  // ───────────────────────────────────────────────────────────────────────────

  @visibleForTesting
  static Future<Map<String, dynamic>> Function()? debugGetMyVerificationStatusOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String entityType,
    required String entityId,
    required String base64File,
    required String fileName,
    required String mimeType,
    String? certificateType,
  })? debugUploadCertificateOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? status})? debugFetchAdminDoctorsVerificationOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({String? status})? debugFetchAdminClinicsVerificationOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String entityType,
    required String entityId,
    required String status,
    String? rejectionReason,
  })? debugAdminVerifyEntityOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String entityType,
    required String entityId,
  })? debugAdminFetchCertificateOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String entityType,
    required String entityId,
    String? note,
  })? debugAdminRequestCertUploadOverride;
  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String entityType,
    required String entityId,
  })? debugAdminFetchAuditHistoryOverride;

  Future<Map<String, dynamic>> getMyVerificationStatus() async {
    if (debugGetMyVerificationStatusOverride != null) {
      return debugGetMyVerificationStatusOverride!();
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/verification/my-status'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'message': 'Unable to load verification status.'};
    } catch (e) {
      return {'success': false, 'message': 'Unable to load verification status: $e'};
    }
  }

  @visibleForTesting
  static Future<http.Response> Function(Uri uri, Map<String, String> headers, String body)?
      debugUploadCertificateHttpPostOverride;

  /// Returns true ONLY when an HTTP 401/403 response specifically indicates an
  /// expired/invalid/bad-signature JWT (never account deactivation/deletion/revocation).
  bool _isRetryableTokenAuthFailure(int statusCode, String responseBody) {
    if (statusCode != 401 && statusCode != 403) return false;
    final lower = responseBody.toLowerCase();
    if (lower.contains('session_revoked') ||
        lower.contains('account_deactivated') ||
        lower.contains('account_deleted') ||
        lower.contains('access denied')) {
      return false;
    }
    if (statusCode == 401) {
      return true;
    }
    return lower.contains('invalid or expired token') ||
        lower.contains('token expired') ||
        lower.contains('jwt expired') ||
        lower.contains('invalid signature');
  }

  Future<Map<String, dynamic>> uploadVerificationCertificate({
    required String entityType, // 'doctor' | 'clinic'
    required String entityId,
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
    String? certificateType,
  }) async {
    if (bytes.isEmpty) {
      return {'success': false, 'message': 'Selected certificate file is empty.'};
    }
    if (bytes.length > 10 * 1024 * 1024) {
      return {'success': false, 'message': 'Certificate file exceeds the 10 MB maximum limit.'};
    }
    final encoded = base64Encode(bytes);
    if (debugUploadCertificateOverride != null) {
      return debugUploadCertificateOverride!(
        entityType: entityType,
        entityId: entityId,
        base64File: encoded,
        fileName: fileName,
        mimeType: mimeType,
        certificateType: certificateType,
      );
    }

    // 1. Pre-flight check: hydrate/refresh expiring access tokens before sending the file payload.
    final activeSession = SessionService().currentSession;
    if (activeSession != null &&
        (activeSession.isAccessTokenExpiringSoon(minRemaining: const Duration(seconds: 60)) ||
            (currentToken ?? '').trim().isEmpty)) {
      await SessionService().ensureAuthenticatedSession();
    } else if ((currentToken ?? '').trim().isEmpty) {
      await SessionService().ensureAuthenticatedSession();
    }

    final pathSeg = entityType == 'clinic' ? 'clinics' : 'doctors';
    final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
      Uri.parse('${ApiConstants.baseUrl}/verification/$pathSeg/$entityId/certificate'),
    );
    final payloadJson = jsonEncode({
      'certificateFileBase64': encoded,
      'certificateFileName': fileName,
      'certificateMimeType': mimeType,
      if (certificateType != null && certificateType.isNotEmpty) 'certificateType': certificateType,
    });

    Future<http.Response> sendPost() {
      final latestToken = (SessionService().currentSession?.token ?? currentToken ?? '').trim();
      if (latestToken.isNotEmpty) {
        setAuthToken(latestToken);
      }
      final headers = _headersWithUser();
      final httpOverride = debugUploadCertificateHttpPostOverride;
      if (httpOverride != null) {
        return httpOverride(uri, headers, payloadJson);
      }
      return http
          .post(uri, headers: headers, body: payloadJson)
          .timeout(const Duration(seconds: 60));
    }

    try {
      final sentToken = (SessionService().currentSession?.token ?? currentToken ?? '').trim();
      var response = await sendPost();

      // 2. Backend authenticateJWT middleware runs BEFORE storage upload, so a 401/403
      //    "Invalid or expired token." response guarantees NO file bytes were uploaded.
      //    Safe to refresh once using single-flight lock and retry exactly once.
      if (_isRetryableTokenAuthFailure(response.statusCode, response.body)) {
        final session = SessionService().currentSession;
        String? freshToken;

        if (session != null) {
          final currentMemToken = session.token.trim();
          if (currentMemToken.isNotEmpty && sentToken.isNotEmpty && currentMemToken != sentToken) {
            freshToken = currentMemToken;
          } else {
            final refreshed = await SessionService().refreshAccessTokenIfNeeded(force: true);
            if (refreshed != null &&
                refreshed.token.trim().isNotEmpty &&
                SessionService().lastRefreshOutcome == AuthRefreshOutcome.succeeded) {
              freshToken = refreshed.token.trim();
            }
          }
        }

        if (freshToken != null && freshToken.isNotEmpty) {
          setAuthToken(freshToken);
          response = await sendPost();
        } else {
          final outcome = SessionService().lastRefreshOutcome;
          if (outcome == AuthRefreshOutcome.transientFailure) {
            return {
              'success': false,
              'code': 'NETWORK_ERROR',
              'message': 'Unable to verify your session due to a network issue. Your file is still selected — please try again.',
            };
          }
          return {
            'success': false,
            'code': 'SESSION_EXPIRED',
            'message': 'Your session has expired. Please log in again to upload your certificate.',
          };
        }
      }

      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['success'] != true &&
              _isRetryableTokenAuthFailure(response.statusCode, response.body)) {
            return {
              'success': false,
              'code': 'SESSION_EXPIRED',
              'message': 'Your session has expired. Please log in again to upload your certificate.',
            };
          }
          return decoded;
        }
      }
      return {'success': false, 'message': 'Failed to upload certificate (HTTP ${response.statusCode}).'};
    } on TimeoutException {
      // Do NOT blindly retry on timeout because the server may have already received the file.
      return {
        'success': false,
        'code': 'UPLOAD_TIMEOUT',
        'message': 'Upload timed out. Please check your connection and try again — your file is still selected.',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to upload certificate: $e'};
    }
  }

  Future<Map<String, dynamic>> fetchAdminDoctorsForVerification({String? status}) async {
    if (debugFetchAdminDoctorsVerificationOverride != null) {
      return debugFetchAdminDoctorsVerificationOverride!(status: status);
    }
    try {
      final queryParams = <String, String>{
        if (status != null && status.trim().isNotEmpty && status != 'ALL') 'status': status.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/dentists/verification'))
          .replace(queryParameters: queryParams.isEmpty ? null : queryParams);
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'doctors': const [], 'message': 'Unable to load doctor verification list.'};
    } catch (e) {
      return {'success': false, 'doctors': const [], 'message': 'Unable to load doctor verification list: $e'};
    }
  }

  Future<Map<String, dynamic>> fetchAdminClinicsForVerification({String? status}) async {
    if (debugFetchAdminClinicsVerificationOverride != null) {
      return debugFetchAdminClinicsVerificationOverride!(status: status);
    }
    try {
      final queryParams = <String, String>{
        if (status != null && status.trim().isNotEmpty && status != 'ALL') 'status': status.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/clinics/verification'))
          .replace(queryParameters: queryParams.isEmpty ? null : queryParams);
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'clinics': const [], 'message': 'Unable to load clinic verification list.'};
    } catch (e) {
      return {'success': false, 'clinics': const [], 'message': 'Unable to load clinic verification list: $e'};
    }
  }

  Future<Map<String, dynamic>> adminReviewVerification({
    required String entityType, // 'doctor' | 'clinic'
    required String entityId,
    required String status, // 'APPROVED' | 'REJECTED' | 'PENDING_VERIFICATION'
    String? rejectionReason,
  }) async {
    if (debugAdminVerifyEntityOverride != null) {
      return debugAdminVerifyEntityOverride!(
        entityType: entityType,
        entityId: entityId,
        status: status,
        rejectionReason: rejectionReason,
      );
    }
    try {
      final pathSeg = entityType == 'clinic' ? 'clinics' : 'dentists';
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/$pathSeg/$entityId/verify'));
      final response = await http
          .patch(
            uri,
            headers: _headersWithUser(),
            body: jsonEncode({
              'status': status,
              if (rejectionReason != null && rejectionReason.trim().isNotEmpty)
                'rejectionReason': rejectionReason.trim(),
            }),
          )
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (response.statusCode < 200 || response.statusCode >= 300) {
            return {
              ...decoded,
              'success': false,
              'statusCode': response.statusCode,
              'message': (decoded['message'] ?? 'Failed to update verification status (HTTP ${response.statusCode}).').toString(),
            };
          }
          return decoded;
        }
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': 'Failed to update verification status (HTTP ${response.statusCode}).',
      };
    } catch (e) {
      return {'success': false, 'message': 'Failed to update verification status: $e'};
    }
  }

  Future<Map<String, dynamic>> adminFetchVerificationCertificate({
    required String entityType, // 'doctor' | 'clinic'
    required String entityId,
  }) async {
    if (debugAdminFetchCertificateOverride != null) {
      return debugAdminFetchCertificateOverride!(
        entityType: entityType,
        entityId: entityId,
      );
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/verification/certificate/$entityType/$entityId'))
          .replace(queryParameters: {'format': 'json'});
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'message': 'Failed to retrieve certificate document.'};
    } catch (e) {
      return {'success': false, 'message': 'Failed to retrieve certificate document: $e'};
    }
  }

  Future<Map<String, dynamic>> adminRequestCertificateUpload({
    required String entityType, // 'doctor' | 'clinic'
    required String entityId,
    String? note,
  }) async {
    if (debugAdminRequestCertUploadOverride != null) {
      return debugAdminRequestCertUploadOverride!(
        entityType: entityType,
        entityId: entityId,
        note: note,
      );
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/verification/request-upload/$entityType/$entityId'));
      final response = await http
          .post(
            uri,
            headers: _headersWithUser(),
            body: jsonEncode({
              if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
            }),
          )
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'message': 'Failed to send certificate upload request.'};
    } catch (e) {
      return {'success': false, 'message': 'Failed to send certificate upload request: $e'};
    }
  }

  Future<Map<String, dynamic>> adminFetchVerificationAuditHistory({
    required String entityType, // 'doctor' | 'clinic'
    required String entityId,
  }) async {
    if (debugAdminFetchAuditHistoryOverride != null) {
      return debugAdminFetchAuditHistoryOverride!(
        entityType: entityType,
        entityId: entityId,
      );
    }
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/verification/audit-history/$entityType/$entityId'));
      final response = await _httpGet(uri, headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 35));
      if (response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
      return {'success': false, 'auditHistory': const []};
    } catch (e) {
      return {'success': false, 'auditHistory': const [], 'message': e.toString()};
    }
  }

  // ───────────────────────────────────────────────────────────────────────────
  // ADMIN ACTIVITY CALENDAR (DAILY QUICK REVIEW) & COMPLETE DATA EXPORT
  // ───────────────────────────────────────────────────────────────────────────

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String month,
    String? date,
    String? search,
    String? status,
    bool includeDay,
  })? debugFetchAdminActivityCalendarMonthOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String date,
    String? search,
    String? status,
  })? debugFetchAdminActivityCalendarDayOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String category,
    String? fromDate,
    String? toDate,
    String? status,
    String? doctorId,
    String? clinicId,
  })? debugFetchAdminDataExportPreviewOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function({
    required String category,
    required String format,
    String? fromDate,
    String? toDate,
    String? status,
    String? doctorId,
    String? clinicId,
  })? debugDownloadAdminDataExportOverride;

  /// Admin: Fetch monthly Activity Calendar counts (+ optional selected day detail)
  Future<Map<String, dynamic>> fetchAdminActivityCalendarMonth({
    required String month,
    String? date,
    String? search,
    String? status,
    bool includeDay = true,
  }) async {
    final override = debugFetchAdminActivityCalendarMonthOverride;
    if (override != null) {
      return override(
        month: month,
        date: date,
        search: search,
        status: status,
        includeDay: includeDay,
      );
    }
    try {
      final query = <String, String>{
        'month': month.trim(),
        'includeDay': includeDay ? 'true' : 'false',
        if (date != null && date.trim().isNotEmpty) 'date': date.trim(),
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (status != null && status.trim().isNotEmpty && status.trim().toLowerCase() != 'all')
          'status': status.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/activity-calendar'))
          .replace(queryParameters: query);
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 40));

      Map<String, dynamic> decoded = {};
      if (response.body.isNotEmpty) {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) decoded = Map<String, dynamic>.from(parsed);
      }
      if (response.statusCode == 200 && decoded['success'] == true) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': decoded['message'] ?? 'Unable to load Activity Calendar.',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to load Activity Calendar: $e',
      };
    }
  }

  /// Admin: Fetch complete daily quick-review summary for a single date (YYYY-MM-DD)
  Future<Map<String, dynamic>> fetchAdminActivityCalendarDay({
    required String date,
    String? search,
    String? status,
  }) async {
    final override = debugFetchAdminActivityCalendarDayOverride;
    if (override != null) {
      return override(date: date, search: search, status: status);
    }
    try {
      final query = <String, String>{
        'date': date.trim(),
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        if (status != null && status.trim().isNotEmpty && status.trim().toLowerCase() != 'all')
          'status': status.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/activity-calendar/day'))
          .replace(queryParameters: query);
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 40));

      Map<String, dynamic> decoded = {};
      if (response.body.isNotEmpty) {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) decoded = Map<String, dynamic>.from(parsed);
      }
      if (response.statusCode == 200 && decoded['success'] == true) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': decoded['message'] ?? 'Unable to load daily activity summary.',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to load daily activity summary: $e',
      };
    }
  }

  /// Main Admin: Preview filtered export record count & available filter options
  Future<Map<String, dynamic>> fetchAdminDataExportPreview({
    required String category,
    String? fromDate,
    String? toDate,
    String? status,
    String? doctorId,
    String? clinicId,
  }) async {
    final override = debugFetchAdminDataExportPreviewOverride;
    if (override != null) {
      return override(
        category: category,
        fromDate: fromDate,
        toDate: toDate,
        status: status,
        doctorId: doctorId,
        clinicId: clinicId,
      );
    }
    try {
      final query = <String, String>{
        'category': category.trim(),
        if (fromDate != null && fromDate.trim().isNotEmpty) 'fromDate': fromDate.trim(),
        if (toDate != null && toDate.trim().isNotEmpty) 'toDate': toDate.trim(),
        if (status != null && status.trim().isNotEmpty && status.trim().toLowerCase() != 'all')
          'status': status.trim(),
        if (doctorId != null && doctorId.trim().isNotEmpty && doctorId.trim().toLowerCase() != 'all')
          'doctorId': doctorId.trim(),
        if (clinicId != null && clinicId.trim().isNotEmpty && clinicId.trim().toLowerCase() != 'all')
          'clinicId': clinicId.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/data-export/preview'))
          .replace(queryParameters: query);
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 45));

      Map<String, dynamic> decoded = {};
      if (response.body.isNotEmpty) {
        final parsed = jsonDecode(response.body);
        if (parsed is Map) decoded = Map<String, dynamic>.from(parsed);
      }
      if (response.statusCode == 200 && decoded['success'] == true) {
        return decoded;
      }
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': decoded['message'] ?? 'Unable to calculate export preview.',
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Unable to calculate export preview: $e',
      };
    }
  }

  /// Main Admin: Download filtered application data in Excel (.xlsx), CSV (.csv), or PDF (.pdf)
  Future<Map<String, dynamic>> downloadAdminDataExport({
    required String category,
    required String format,
    String? fromDate,
    String? toDate,
    String? status,
    String? doctorId,
    String? clinicId,
  }) async {
    final override = debugDownloadAdminDataExportOverride;
    if (override != null) {
      return override(
        category: category,
        format: format,
        fromDate: fromDate,
        toDate: toDate,
        status: status,
        doctorId: doctorId,
        clinicId: clinicId,
      );
    }
    try {
      final cleanFormat = format.trim().toLowerCase();
      final query = <String, String>{
        'category': category.trim(),
        'format': cleanFormat,
        if (fromDate != null && fromDate.trim().isNotEmpty) 'fromDate': fromDate.trim(),
        if (toDate != null && toDate.trim().isNotEmpty) 'toDate': toDate.trim(),
        if (status != null && status.trim().isNotEmpty && status.trim().toLowerCase() != 'all')
          'status': status.trim(),
        if (doctorId != null && doctorId.trim().isNotEmpty && doctorId.trim().toLowerCase() != 'all')
          'doctorId': doctorId.trim(),
        if (clinicId != null && clinicId.trim().isNotEmpty && clinicId.trim().toLowerCase() != 'all')
          'clinicId': clinicId.trim(),
      };
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(Uri.parse('${ApiConstants.baseUrl}/admin/data-export/download'))
          .replace(queryParameters: query);
      final response = await _httpGet(
        uri,
        headers: {..._headersWithUser(), 'Cache-Control': 'no-cache'},
      ).timeout(const Duration(seconds: 90));

      if (response.statusCode == 200) {
        final contentType = (response.headers['content-type'] ?? '').split(';').first.trim();
        final countHeader = response.headers['x-export-record-count'];
        final recordCount = int.tryParse((countHeader ?? '').trim());
        String fileName = (response.headers['x-export-filename'] ?? '').trim();
        if (fileName.isEmpty) {
          final disp = response.headers['content-disposition'] ?? '';
          final match = RegExp(r'filename="?([^";]+)"?').firstMatch(disp);
          if (match != null && (match.group(1) ?? '').trim().isNotEmpty) {
            fileName = match.group(1)!.trim();
          } else {
            fileName = 'gs_health_${category.trim()}.$cleanFormat';
          }
        }
        return {
          'success': true,
          'bytes': response.bodyBytes,
          'fileName': fileName,
          'mimeType': contentType.isNotEmpty
              ? contentType
              : (cleanFormat == 'xlsx'
                  ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
                  : (cleanFormat == 'pdf' ? 'application/pdf' : 'text/csv; charset=utf-8')),
          'recordCount': recordCount,
        };
      }

      String errMsg = 'Failed to download export (HTTP ${response.statusCode}).';
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map && parsed['message'] != null) {
          errMsg = parsed['message'].toString();
        }
      } catch (_) {}
      return {
        'success': false,
        'statusCode': response.statusCode,
        'message': errMsg,
      };
    } catch (e) {
      return {
        'success': false,
        'message': 'Export download failed: $e',
      };
    }
  }

  // ── Admin-Managed Sponsored Ads CRUD ───────────────────────────────────────

  /// Public read: fetch active sponsored ads for a given audience (`patient`, `doctor`, `clinic`, `all`).
  Future<List<Map<String, dynamic>>> fetchSponsoredAds({String? audience}) async {
    try {
      final base = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/ads'),
      );
      final cleanAudience = (audience ?? '').trim().toLowerCase();
      final uri = cleanAudience.isNotEmpty
          ? base.replace(queryParameters: {'audience': cleanAudience})
          : base;
      final response = await _httpGet(uri, headers: _headers)
          .timeout(const Duration(seconds: 35));
      if (response.statusCode == 200 && response.body.isNotEmpty) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['ads'] is List) {
          return (decoded['ads'] as List)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
        }
      }
      return const [];
    } catch (e) {
      debugPrint('fetchSponsoredAds notice: $e');
      return const [];
    }
  }

  /// Main Admin only: fetch all sponsored ads (active and inactive).
  Future<Map<String, dynamic>> fetchAdminSponsoredAds() async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/admin/ads'),
      );
      final response = await _httpGet(uri, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {'success': false, 'statusCode': response.statusCode, 'ads': const []};
    } catch (e) {
      return {'success': false, 'message': 'Unable to load sponsored ads: $e', 'ads': const []};
    }
  }

  /// Main Admin only: create a sponsored ad.
  Future<Map<String, dynamic>> createSponsoredAd(Map<String, dynamic> payload) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/admin/ads'),
      );
      final response = await _httpPost(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': (response.statusCode == 200 || response.statusCode == 201) &&
              decoded['success'] == true,
        };
      }
      return {'success': false, 'statusCode': response.statusCode, 'message': 'Failed to create ad.'};
    } catch (e) {
      return {'success': false, 'message': 'Unable to create ad: $e'};
    }
  }

  /// Main Admin only: update a sponsored ad.
  Future<Map<String, dynamic>> updateSponsoredAd(
    String id,
    Map<String, dynamic> payload,
  ) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/admin/ads/$id'),
      );
      final response = await _httpPut(
        uri,
        headers: _headersWithUser(),
        body: jsonEncode(payload),
      ).timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {'success': false, 'statusCode': response.statusCode, 'message': 'Failed to update ad.'};
    } catch (e) {
      return {'success': false, 'message': 'Unable to update ad: $e'};
    }
  }

  /// Main Admin only: delete a sponsored ad.
  Future<Map<String, dynamic>> deleteSponsoredAd(String id) async {
    try {
      final uri = EdgeFunctionRouter.rewriteUriForEdgeFunctions(
        Uri.parse('${ApiConstants.baseUrl}/admin/ads/$id'),
      );
      final response = await _httpDelete(uri, headers: _headersWithUser())
          .timeout(const Duration(seconds: 35));
      final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : {};
      if (decoded is Map) {
        return {
          ...Map<String, dynamic>.from(decoded),
          'statusCode': response.statusCode,
          'success': response.statusCode == 200 && decoded['success'] == true,
        };
      }
      return {'success': false, 'statusCode': response.statusCode, 'message': 'Failed to delete ad.'};
    } catch (e) {
      return {'success': false, 'message': 'Unable to delete ad: $e'};
    }
  }

  /// Main Admin only: upload a sponsored ad banner image to `dentaguru-storage/ads/`.
  Future<Map<String, dynamic>> uploadSponsoredAdImage({
    required Uint8List bytes,
    required String fileName,
  }) async {
    final token = (currentToken ?? '').trim();
    final safeName = fileName.trim().isNotEmpty ? fileName.trim() : 'ad_banner.jpg';
    final ext = safeName.split('.').last.toLowerCase();
    final mime = ext == 'png'
        ? 'image/png'
        : (ext == 'webp' ? 'image/webp' : 'image/jpeg');

    if (token.isNotEmpty && !token.startsWith('sb_direct_')) {
      try {
        final uploadUri = _prepareEdgeUri(Uri.parse(ApiConstants.upload));
        final request = http.MultipartRequest('POST', uploadUri);
        final edgeHeaders = _prepareEdgeHeaders(uploadUri, {'Authorization': 'Bearer $token'});
        if (edgeHeaders != null) request.headers.addAll(edgeHeaders);
        request.fields['folder'] = 'ads';
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            bytes,
            filename: safeName,
            contentType: http.MediaType.parse(mime),
          ),
        );
        final streamed = await request.send().timeout(const Duration(seconds: 35));
        final response = await http.Response.fromStream(streamed);
        final decoded = response.body.isNotEmpty ? jsonDecode(response.body) : null;
        if ((response.statusCode == 200 || response.statusCode == 201) &&
            decoded is Map &&
            decoded['success'] == true) {
          final url = (decoded['url'] ?? '').toString().trim();
          if (url.isNotEmpty) {
            return {'success': true, 'url': url};
          }
        }
      } catch (e) {
        debugPrint('uploadSponsoredAdImage Edge notice: $e');
      }
    }

    // Fallback: direct upload to public dentaguru-storage/ads/ bucket
    final sb = SupabaseService.safeClient;
    if (sb != null) {
      try {
        final cleanBase = safeName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
        final path = 'ads/${DateTime.now().millisecondsSinceEpoch}_$cleanBase';
        await sb.storage.from('dentaguru-storage').uploadBinary(
              path,
              bytes,
              fileOptions: FileOptions(contentType: mime, upsert: true),
            );
        final publicUrl = sb.storage.from('dentaguru-storage').getPublicUrl(path);
        return {'success': true, 'url': publicUrl};
      } catch (e) {
        return {'success': false, 'message': 'Failed to upload ad image: $e'};
      }
    }

    return {'success': false, 'message': 'Image upload service unavailable.'};
  }
}




