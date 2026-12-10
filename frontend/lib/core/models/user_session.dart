import 'dart:convert';

/// Model representing an authenticated user session in DentaGuru.
class UserSession {
  final String token;
  final String? refreshToken;
  final String? sessionId;
  final String userId;
  final String role;
  final String? email;
  final String? phone;
  final String? name;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final String? realtimeToken;
  final DateTime? realtimeTokenExpiresAt;
  final Map<String, dynamic> metadata;

  const UserSession({
    required this.token,
    this.refreshToken,
    this.sessionId,
    required this.userId,
    required this.role,
    this.email,
    this.phone,
    this.name,
    required this.createdAt,
    this.expiresAt,
    this.realtimeToken,
    this.realtimeTokenExpiresAt,
    this.metadata = const {},
  });

  bool get isAdminOrSubAdmin {
    final normalized = role.trim().toLowerCase();
    return normalized.contains('admin') || normalized.contains('coordinator');
  }

  /// Decodes the JWT `exp` claim locally (if `token` is a standard JWT) to check
  /// whether the access token is expired or expiring within [minRemaining].
  bool isAccessTokenExpiringSoon({Duration minRemaining = const Duration(minutes: 2)}) {
    final raw = token.trim();
    if (raw.isEmpty) return true;
    final parts = raw.split('.');
    if (parts.length != 3) return false;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (decoded is Map && decoded['exp'] != null) {
        final expSeconds = int.tryParse(decoded['exp'].toString());
        if (expSeconds != null && expSeconds > 0) {
          final expTime = DateTime.fromMillisecondsSinceEpoch(expSeconds * 1000, isUtc: true);
          return DateTime.now().toUtc().add(minRemaining).isAfter(expTime);
        }
      }
    } catch (_) {}
    return false;
  }

  /// Canonical `public.users.id` across all roles (resolves Doctor dual-ID where `userId` may hold `dentists.id`).
  String get canonicalUserId {
    final accountId = (metadata['accountUserId'] ?? metadata['userId'] ?? '').toString().trim();
    if (accountId.isNotEmpty) return accountId;
    return userId.trim();
  }

  /// Optional `public.dentists.id` for Doctor accounts.
  String? get dentistId {
    final dId = (metadata['dentistId'] ?? '').toString().trim();
    if (dId.isNotEmpty) return dId;
    final norm = role.trim().toLowerCase();
    if (norm.contains('dentist') || norm.contains('doctor')) {
      return userId.trim().isNotEmpty ? userId.trim() : null;
    }
    return null;
  }

  /// Optional `public.clinics.id` for Clinic or Clinic-affiliated Doctor accounts.
  String? get clinicId {
    final cId = (metadata['clinicId'] ?? metadata['clinic_id'] ?? '').toString().trim();
    return cId.isNotEmpty ? cId : null;
  }

  /// Returns true when a non-expired Supabase Realtime JWT is present (with safety margin before expiry).
  bool hasValidRealtimeToken({Duration minRemaining = const Duration(seconds: 90)}) {
    final rt = (realtimeToken ?? '').trim();
    if (rt.isEmpty) return false;
    if (realtimeTokenExpiresAt == null) return true;
    return DateTime.now().add(minRemaining).isBefore(realtimeTokenExpiresAt!);
  }

  /// Check if the saved session has exceeded its expiration threshold
  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().isAfter(expiresAt!);
  }

  /// Get the appropriate dashboard route for this user role
  String get targetRoute {
    final normalized = role.trim().toLowerCase();
    if (normalized.contains('dentist') || normalized.contains('doctor')) {
      return '/dentist';
    }
    if (normalized.contains('clinic')) {
      return '/clinic';
    }
    if (normalized.contains('sub-admin') ||
        normalized.contains('subadmin') ||
        normalized.contains('sub_admin') ||
        normalized.contains('coordinator')) {
      return '/sub-admin';
    }
    if (normalized.contains('admin')) {
      return '/admin';
    }
    return '/patient';
  }

  /// Normalized role display title
  String get displayRole {
    final normalized = role.trim().toLowerCase();
    if (normalized.contains('dentist') || normalized.contains('doctor')) {
      return 'Doctor';
    }
    if (normalized.contains('clinic')) {
      return 'Clinic';
    }
    if (normalized.contains('sub-admin') ||
        normalized.contains('subadmin') ||
        normalized.contains('sub_admin') ||
        normalized.contains('coordinator')) {
      return 'Coordinator';
    }
    if (normalized.contains('admin')) {
      return 'Admin';
    }
    return 'Patient';
  }

  Map<String, dynamic> toJson() {
    return {
      'token': token,
      if (refreshToken != null && refreshToken!.isNotEmpty) 'refreshToken': refreshToken,
      if (sessionId != null && sessionId!.isNotEmpty) 'sessionId': sessionId,
      'userId': userId,
      'role': role,
      'email': email,
      'phone': phone,
      'name': name,
      'createdAt': createdAt.toIso8601String(),
      'expiresAt': expiresAt?.toIso8601String(),
      if (realtimeToken != null) 'realtimeToken': realtimeToken,
      if (realtimeTokenExpiresAt != null) 'realtimeTokenExpiresAt': realtimeTokenExpiresAt!.toIso8601String(),
      'metadata': metadata,
    };
  }

  factory UserSession.fromJson(Map<String, dynamic> json) {
    return UserSession(
      token: (json['token'] ?? '').toString(),
      refreshToken: json['refreshToken']?.toString(),
      sessionId: json['sessionId']?.toString(),
      userId: (json['userId'] ?? '').toString(),
      role: (json['role'] ?? 'Patient').toString(),
      email: json['email']?.toString(),
      phone: json['phone']?.toString(),
      name: json['name']?.toString(),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
      expiresAt: json['expiresAt'] != null
          ? DateTime.tryParse(json['expiresAt'].toString())
          : null,
      realtimeToken: json['realtimeToken']?.toString(),
      realtimeTokenExpiresAt: json['realtimeTokenExpiresAt'] != null
          ? DateTime.tryParse(json['realtimeTokenExpiresAt'].toString())
          : null,
      metadata: json['metadata'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['metadata'])
          : {},
    );
  }

  String serialize() => jsonEncode(toJson());

  static UserSession? deserialize(String? rawJson) {
    if (rawJson == null || rawJson.trim().isEmpty) return null;
    try {
      final map = jsonDecode(rawJson);
      if (map is Map<String, dynamic>) {
        return UserSession.fromJson(map);
      }
    } catch (_) {}
    return null;
  }

  UserSession copyWith({
    String? token,
    String? refreshToken,
    String? sessionId,
    String? userId,
    String? role,
    String? email,
    String? phone,
    String? name,
    DateTime? createdAt,
    DateTime? expiresAt,
    String? realtimeToken,
    DateTime? realtimeTokenExpiresAt,
    Map<String, dynamic>? metadata,
  }) {
    return UserSession(
      token: token ?? this.token,
      refreshToken: refreshToken ?? this.refreshToken,
      sessionId: sessionId ?? this.sessionId,
      userId: userId ?? this.userId,
      role: role ?? this.role,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      name: name ?? this.name,
      createdAt: createdAt ?? this.createdAt,
      expiresAt: expiresAt ?? this.expiresAt,
      realtimeToken: realtimeToken ?? this.realtimeToken,
      realtimeTokenExpiresAt: realtimeTokenExpiresAt ?? this.realtimeTokenExpiresAt,
      metadata: metadata ?? this.metadata,
    );
  }
}

/// Model representing an active authenticated device session returned by `/auth/sessions`.
class DeviceSessionInfo {
  final String id;
  final String deviceId;
  final String deviceName;
  final String deviceType; // mobile | tablet | desktop | web | unknown
  final String platform;   // android | ios | web | windows | macos | linux | unknown
  final String? appVersion;
  final String? ipAddress;
  final bool isActive;
  final bool isCurrentDevice;
  final DateTime? createdAt;
  final DateTime? lastActiveAt;
  final DateTime? expiresAt;

  const DeviceSessionInfo({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    this.deviceType = 'unknown',
    this.platform = 'unknown',
    this.appVersion,
    this.ipAddress,
    this.isActive = true,
    this.isCurrentDevice = false,
    this.createdAt,
    this.lastActiveAt,
    this.expiresAt,
  });

  factory DeviceSessionInfo.fromJson(Map<String, dynamic> json) {
    return DeviceSessionInfo(
      id: (json['id'] ?? '').toString().trim(),
      deviceId: (json['deviceId'] ?? json['device_id'] ?? '').toString().trim(),
      deviceName: (json['deviceName'] ?? json['device_name'] ?? 'Unknown Device').toString().trim(),
      deviceType: (json['deviceType'] ?? json['device_type'] ?? 'unknown').toString().trim().toLowerCase(),
      platform: (json['platform'] ?? 'unknown').toString().trim().toLowerCase(),
      appVersion: json['appVersion']?.toString() ?? json['app_version']?.toString(),
      ipAddress: json['ipAddress']?.toString() ?? json['ip_address']?.toString(),
      isActive: json['isActive'] != false && json['is_active'] != false,
      isCurrentDevice: json['isCurrentDevice'] == true || json['is_current_device'] == true,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString())
          : (json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null),
      lastActiveAt: json['lastActiveAt'] != null
          ? DateTime.tryParse(json['lastActiveAt'].toString())
          : (json['last_active_at'] != null ? DateTime.tryParse(json['last_active_at'].toString()) : null),
      expiresAt: json['expiresAt'] != null
          ? DateTime.tryParse(json['expiresAt'].toString())
          : (json['expires_at'] != null ? DateTime.tryParse(json['expires_at'].toString()) : null),
    );
  }
}
