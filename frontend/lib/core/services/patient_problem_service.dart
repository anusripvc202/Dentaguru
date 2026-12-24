import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api_service.dart';
import 'app_badge_service.dart';
import 'firebase_service.dart';
import 'session_service.dart';
import 'supabase_service.dart';
import '../l10n/patient_locale_service.dart';
import '../constants/api_constants.dart';
import '../constants/booking_rules_config.dart';
import '../constants/patient_profile_requirements.dart';
import '../models/referral_model.dart';
import '../models/user_session.dart';
import '../models/doctor_availability.dart';
import '../models/medical_specialty_model.dart';
import '../models/sponsored_ad_model.dart';
import '../models/specialty_clinical_config.dart';
import '../utils/clinic_directions_helper.dart';
import '../widgets/gs_cached_network_image.dart';

/// Explicit registration verification state for the authenticated Patient.
///
/// Never treat `loading` or `error` as `registered`.
enum PatientRegistrationStatus {
  /// Checking patient registration status against backend / session.
  loading,

  /// Patient registration is verified complete (or verified existing patient).
  registered,

  /// Patient registration is verified incomplete; mandatory Registration Form required.
  incomplete,

  /// Registration status could not be verified due to an API/network error.
  error,
}

/// Model representing a Doctor/Dentist registered in DentaGuru platform
class DoctorModel {
  final String id;
  final String userId;
  final String clinicId;
  final String name;
  final String specialty;
  final String department;
  final String qualification;
  final int experienceYears;
  final double rating;
  final int reviewCount;
  final String clinicName;
  final String
      phone; // Public clinic contact display string (NEVER personal phone)
  final String personalPhone; // Admin / GS Health authorized / Doctor self ONLY
  final String personalPhoneCountryCode;
  final String clinicPhone; // Public contact number visible to patients
  final String clinicPhoneCountryCode;
  final bool useSameContactNumber;
  final bool canViewPersonalPhone;
  final String email;
  final String
      status; // 'Online', 'Offline', 'Available', 'Busy', 'Unavailable'
  final String
      onlineStatus; // Optional explicit online presence ('Online', 'Offline', 'Busy')
  final String
      verificationStatus; // 'VERIFIED', 'PENDING_VERIFICATION', 'REJECTED', 'SUSPENDED'
  final List<String> nextAvailableSlots;
  final String consultationFee;
  final String licenseNumber;
  final Uint8List? photoBytes;
  final String? profileImageUrl;
  final String clinicAddress;
  final String pincode;
  final String city;
  final String state;
  final String district;
  final String districtId;
  final String bio;
  final List<String> languages;
  final double? latitude;
  final double? longitude;
  final String placeId;
  final String mapsUrl;
  final double? distanceKm;
  final Map<String, String> procedureFees;
  final bool onlineConsultationEnabled;
  final bool inPersonConsultationEnabled;
  final bool isDeleted;
  final String accountStatus;
  final List<Map<String, String>> associatedClinics;

  static const Set<String> _deletedStatuses = {
    'DELETED',
    'PERMANENTLY_DELETED',
    'SOFT_DELETED',
    'ACCOUNT_DELETED',
    'REMOVED',
    'PURGED',
  };

  DoctorModel({
    required this.id,
    this.userId = '',
    this.clinicId = '',
    required this.name,
    required this.specialty,
    this.department = '',
    required this.qualification,
    required this.experienceYears,
    required this.rating,
    required this.reviewCount,
    required this.clinicName,
    required this.phone,
    this.personalPhone = '',
    this.personalPhoneCountryCode = '+91',
    this.clinicPhone = '',
    this.clinicPhoneCountryCode = '+91',
    this.useSameContactNumber = false,
    this.canViewPersonalPhone = false,
    required this.email,
    required this.status,
    this.onlineStatus = '',
    this.verificationStatus = 'VERIFIED',
    required this.nextAvailableSlots,
    required this.consultationFee,
    this.licenseNumber = 'MED-LIC-REG',
    this.photoBytes,
    this.profileImageUrl,
    this.clinicAddress = '',
    this.pincode = '',
    this.city = '',
    this.state = '',
    this.district = '',
    this.districtId = '',
    this.bio = '',
    this.languages = const ['English'],
    this.latitude,
    this.longitude,
    this.placeId = '',
    this.mapsUrl = '',
    this.distanceKm,
    this.onlineConsultationEnabled = false,
    this.inPersonConsultationEnabled = true,
    this.isDeleted = false,
    this.accountStatus = 'ACTIVE',
    List<Map<String, String>>? associatedClinics,
    Map<String, String>? procedureFees,
  })  : associatedClinics = associatedClinics ?? const [],
        procedureFees = procedureFees ?? const {};

  bool get isAccountDeleted =>
      isDeleted ||
      _deletedStatuses.contains(accountStatus.trim().toUpperCase()) ||
      _deletedStatuses.contains(status.trim().toUpperCase()) ||
      _deletedStatuses.contains(verificationStatus.trim().toUpperCase());

  bool get isPubliclyEligible {
    if (isAccountDeleted) return false;
    final acc = accountStatus.trim().toUpperCase();
    if (acc == 'SUSPENDED' || acc == 'INACTIVE' || acc == 'DISABLED') {
      return false;
    }
    final v = verificationStatus.trim().toUpperCase();
    if (v == 'PENDING_VERIFICATION' ||
        v == 'PENDING' ||
        v == 'REJECTED' ||
        v == 'SUSPENDED') {
      return false;
    }
    return name.trim().isNotEmpty;
  }

  static bool? _parseBoolFlag(dynamic val) {
    if (val is bool) return val;
    if (val is num) return val != 0;
    if (val is String) {
      final s = val.trim().toLowerCase();
      if (s == 'true' || s == '1' || s == 'yes' || s == 'on' || s == 'enabled') {
        return true;
      }
      if (s == 'false' ||
          s == '0' ||
          s == 'no' ||
          s == 'off' ||
          s == 'disabled') {
        return false;
      }
    }
    return null;
  }

  /// Resolves Online & In-Person consultation support from raw JSON.
  /// CRITICAL: Doctors with unknown consultation availability default to
  /// `onlineConsultationEnabled = false` and `inPersonConsultationEnabled = true`.
  static ({bool online, bool inPerson}) parseConsultationModes(
      Map<dynamic, dynamic> json) {
    Map<String, dynamic> uMeta = {};
    final userObj = json['users'] is Map
        ? (json['users'] as Map)
        : (json['user'] is Map ? (json['user'] as Map) : const {});
    final rawToken = (userObj['device_token'] ?? json['device_token'] ?? '')
        .toString()
        .trim();
    if (rawToken.startsWith('{') && rawToken.endsWith('}')) {
      try {
        final decoded = jsonDecode(rawToken);
        if (decoded is Map) {
          uMeta = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }

    final explicitOnline = _parseBoolFlag(
      json['onlineConsultationEnabled'] ??
          json['online_consultation_enabled'] ??
          json['supportsOnlineConsultation'] ??
          json['supports_online_consultation'] ??
          json['supportsOnline'] ??
          json['supports_online'] ??
          uMeta['onlineConsultationEnabled'] ??
          uMeta['online_consultation_enabled'] ??
          uMeta['supportsOnlineConsultation'],
    );
    final explicitInPerson = _parseBoolFlag(
      json['inPersonConsultationEnabled'] ??
          json['in_person_consultation_enabled'] ??
          json['offlineConsultationEnabled'] ??
          json['offline_consultation_enabled'] ??
          json['supportsInPersonConsultation'] ??
          json['supports_in_person_consultation'] ??
          uMeta['inPersonConsultationEnabled'] ??
          uMeta['in_person_consultation_enabled'] ??
          uMeta['supportsInPersonConsultation'],
    );

    bool? textOnline;
    bool? textInPerson;
    final rawMode = (json['consultationMode'] ??
            json['consultation_mode'] ??
            uMeta['consultationMode'] ??
            uMeta['consultation_mode'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    if (rawMode.isNotEmpty) {
      if (rawMode == 'both' ||
          rawMode == 'hybrid' ||
          (rawMode.contains('online') &&
              (rawMode.contains('offline') ||
                  rawMode.contains('in-person') ||
                  rawMode.contains('clinic')))) {
        textOnline = true;
        textInPerson = true;
      } else if (rawMode == 'online' ||
          rawMode == 'online only' ||
          rawMode == 'online_only' ||
          rawMode == 'online-only') {
        textOnline = true;
        textInPerson = false;
      } else if (rawMode == 'offline' ||
          rawMode == 'in-person' ||
          rawMode == 'in_person' ||
          rawMode == 'clinic' ||
          rawMode == 'offline only' ||
          rawMode == 'in-person only') {
        textOnline = false;
        textInPerson = true;
      }
    }

    return (
      online: explicitOnline ?? textOnline ?? false,
      inPerson: explicitInPerson ?? textInPerson ?? true,
    );
  }

  /// True when the doctor supports Online Consultation AND is available for bookings.
  bool get supportsOnlineConsultation =>
      isAvailable && onlineConsultationEnabled;

  /// True when the doctor supports In-Person Clinic Consultation AND is available for bookings.
  bool get supportsInPersonConsultation =>
      isAvailable && inPersonConsultationEnabled;

  /// True when the doctor provides ONLY Online consultations.
  bool get isOnlineOnlyDoctor =>
      onlineConsultationEnabled && !inPersonConsultationEnabled;

  /// True when the doctor provides ONLY In-Person clinic consultations.
  bool get isOfflineOnlyDoctor =>
      inPersonConsultationEnabled && !onlineConsultationEnabled;

  /// True when the doctor provides both Online and In-Person consultations.
  bool get supportsBothConsultationModes =>
      onlineConsultationEnabled && inPersonConsultationEnabled;

  String get consultationModeSummaryLabel {
    if (supportsBothConsultationModes) return 'Online & Clinic Consultation';
    if (onlineConsultationEnabled) return 'Online Consultation Only';
    if (inPersonConsultationEnabled) return 'Clinic (In-Person) Consultation';
    return 'Consultation Mode Not Set';
  }

  String get resolvedMapsUrl =>
      ClinicDirectionsHelper.extractSavedMapsUrl(mapsUrl: mapsUrl, placeId: placeId) ?? '';
  bool get hasMapsLink => resolvedMapsUrl.isNotEmpty;
  bool get hasCoordinates =>
      ClinicDirectionsHelper.hasValidCoordinates(latitude, longitude);
  bool get hasPhysicalClinicLocation =>
      hasMapsLink ||
      hasCoordinates ||
      ClinicDirectionsHelper.composeAddressQuery(
        clinicName: clinicName,
        clinicAddress: clinicAddress,
        city: city,
        state: state,
        pincode: pincode,
      ).isNotEmpty;
  String get formattedFullAddress => ClinicDirectionsHelper.composeAddressQuery(
        clinicAddress: clinicAddress,
        city: city,
        state: state,
        pincode: pincode,
      );

  bool get hasClinicContactNumber =>
      clinicPhone.trim().isNotEmpty || phone.trim().isNotEmpty;

  bool get hasClinicContact => hasClinicContactNumber;

  /// Sanitizes an email address for display: strips internal/synthetic/default placeholders
  /// (such as `user_<phone>@dentaguru.internal`, `doctor@dentaguru.com`, `patient@dentaguru.com`)
  /// so unentered email fields never display automatic or dummy values.
  static String sanitizeDisplayEmail(dynamic raw) {
    final trimmed = (raw ?? '').toString().trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    if (lower == 'null' ||
        lower == 'undefined' ||
        lower == 'none' ||
        lower == 'n/a' ||
        lower == 'na' ||
        lower.endsWith('@dentaguru.internal') ||
        lower.endsWith('@gshealth.internal') ||
        lower.endsWith('@placeholder.local') ||
        lower == 'doctor@dentaguru.com' ||
        lower == 'patient@dentaguru.com' ||
        lower == 'clinic@dentaguru.com' ||
        lower == 'no-email@dentaguru.com' ||
        lower == 'noreply@dentaguru.com') {
      return '';
    }
    return trimmed;
  }

  /// Display-safe email actually entered and saved by the doctor (empty string if unset).
  String get displayEmail => DoctorModel.sanitizeDisplayEmail(email);

  /// Public Clinic Contact Number formatted with country code.
  /// NEVER falls back to [personalPhone].
  String get formattedClinicContact {
    final cNum = clinicPhone.trim();
    if (cNum.isNotEmpty) {
      if (cNum.startsWith('+')) return cNum;
      final cc = clinicPhoneCountryCode.trim().isNotEmpty
          ? clinicPhoneCountryCode.trim()
          : '+91';
      return '$cc $cNum';
    }
    final p = phone.trim();
    if (p.isNotEmpty) return p;
    return '';
  }

  /// Patient-safe display label — shows "Clinic Contact Number Not Available" when missing.
  String get displayClinicContactOrUnavailable =>
      formattedClinicContact.isNotEmpty
          ? formattedClinicContact
          : 'Clinic Contact Number Not Available';

  /// Private Personal Contact Number formatted with country code (for Admin / authorized GS Health / Doctor self ONLY).
  String get formattedPersonalContact {
    final pNum = personalPhone.trim();
    if (pNum.isEmpty) return '';
    if (pNum.startsWith('+')) return pNum;
    final cc = personalPhoneCountryCode.trim().isNotEmpty
        ? personalPhoneCountryCode.trim()
        : '+91';
    return '$cc $pNum';
  }

  DoctorModel copyWith({
    String? status,
    String? onlineStatus,
    String? verificationStatus,
    List<String>? nextAvailableSlots,
    String? consultationFee,
    String? clinicName,
    String? clinicAddress,
    String? phone,
    String? personalPhone,
    String? personalPhoneCountryCode,
    String? clinicPhone,
    String? clinicPhoneCountryCode,
    bool? useSameContactNumber,
    bool? canViewPersonalPhone,
    String? city,
    String? state,
    String? pincode,
    double? latitude,
    double? longitude,
    String? placeId,
    String? mapsUrl,
    bool clearCoordinates = false,
    bool? onlineConsultationEnabled,
    bool? inPersonConsultationEnabled,
  }) {
    return DoctorModel(
      id: id,
      userId: userId,
      clinicId: clinicId,
      name: name,
      specialty: specialty,
      qualification: qualification,
      experienceYears: experienceYears,
      rating: rating,
      reviewCount: reviewCount,
      clinicName: clinicName ?? this.clinicName,
      phone: phone ?? this.phone,
      personalPhone: personalPhone ?? this.personalPhone,
      personalPhoneCountryCode:
          personalPhoneCountryCode ?? this.personalPhoneCountryCode,
      clinicPhone: clinicPhone ?? this.clinicPhone,
      clinicPhoneCountryCode:
          clinicPhoneCountryCode ?? this.clinicPhoneCountryCode,
      useSameContactNumber: useSameContactNumber ?? this.useSameContactNumber,
      canViewPersonalPhone: canViewPersonalPhone ?? this.canViewPersonalPhone,
      email: email,
      status: status ?? this.status,
      onlineStatus: onlineStatus ?? this.onlineStatus,
      verificationStatus: verificationStatus ?? this.verificationStatus,
      nextAvailableSlots: nextAvailableSlots ?? this.nextAvailableSlots,
      consultationFee: consultationFee ?? this.consultationFee,
      licenseNumber: licenseNumber,
      photoBytes: photoBytes,
      profileImageUrl: profileImageUrl,
      clinicAddress: clinicAddress ?? this.clinicAddress,
      pincode: pincode ?? this.pincode,
      city: city ?? this.city,
      state: state ?? this.state,
      bio: bio,
      languages: languages,
      latitude: clearCoordinates ? null : (latitude ?? this.latitude),
      longitude: clearCoordinates ? null : (longitude ?? this.longitude),
      placeId: clearCoordinates ? '' : (placeId ?? this.placeId),
      mapsUrl: clearCoordinates ? '' : (mapsUrl ?? this.mapsUrl),
      onlineConsultationEnabled:
          onlineConsultationEnabled ?? this.onlineConsultationEnabled,
      inPersonConsultationEnabled:
          inPersonConsultationEnabled ?? this.inPersonConsultationEnabled,
      procedureFees: procedureFees,
    );
  }

  bool get verified => verificationStatus.trim().toUpperCase() == 'VERIFIED';

  /// Returns true when the doctor's schedule availability is ON and the account is not suspended.
  /// Distinguishes online presence ('Offline' presence while schedule is 'Available') from schedule OFF ('Unavailable').
  bool get isAvailable {
    if (isAccountDeleted) return false;
    if (verificationStatus.trim().toUpperCase() == 'SUSPENDED') return false;
    final s = status.trim().toLowerCase();
    return s != 'offline' &&
        s != 'unavailable' &&
        s != 'inactive' &&
        s != 'on leave' &&
        s != 'on_leave' &&
        s != 'off' &&
        s != 'false' &&
        s != 'disabled' &&
        s != 'suspended';
  }

  /// Returns true when the doctor is currently online for live/online consultations.
  bool get isOnline {
    if (!isAvailable) return false;
    final presence = onlineStatus.trim().toLowerCase();
    if (presence.isNotEmpty) {
      return presence == 'online';
    }
    final s = status.trim().toLowerCase();
    return s == 'online' || s == 'available';
  }

  /// Returns true when the doctor is currently marked Busy / In Consultation.
  bool get isBusy {
    final presence = onlineStatus.trim().toLowerCase();
    final s = status.trim().toLowerCase();
    return presence == 'busy' ||
        s == 'busy' ||
        s == 'in consultation' ||
        s == 'in_consultation';
  }

  /// Canonical 5-state display badge ('Online', 'Offline', 'Available', 'Busy', 'Unavailable').
  String get displayStatusBadge {
    if (!isAvailable) return 'Unavailable';
    if (isBusy) return 'Busy';
    final presence = onlineStatus.trim().toLowerCase();
    final s = status.trim().toLowerCase();
    if (presence == 'online' || s == 'online') return 'Online';
    if (presence == 'offline') return 'Available';
    return 'Available';
  }

  String getFeeForCategory(String category) {
    if (procedureFees.containsKey(category)) {
      return procedureFees[category]!;
    }
    final catLower = category.toLowerCase();
    for (final entry in procedureFees.entries) {
      final keyLower = entry.key.toLowerCase();
      if (catLower.contains(keyLower) || keyLower.contains(catLower)) {
        return entry.value;
      }
    }
    return consultationFee;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'clinicId': clinicId,
        'name': name,
        'specialty': specialty,
        'department': department,
        'qualification': qualification,
        'experienceYears': experienceYears,
        'rating': rating,
        'reviewCount': reviewCount,
        'clinicName': clinicName,
        'phone': phone,
        'clinicPhone': clinicPhone,
        'clinicPhoneCountryCode': clinicPhoneCountryCode,
        if (personalPhone.isNotEmpty) 'personalPhone': personalPhone,
        if (personalPhone.isNotEmpty)
          'personalPhoneCountryCode': personalPhoneCountryCode,
        'useSameContactNumber': useSameContactNumber,
        'canViewPersonalPhone': canViewPersonalPhone,
        'email': email,
        'status': status,
        'onlineStatus': onlineStatus,
        'verificationStatus': verificationStatus,
        'nextAvailableSlots': nextAvailableSlots,
        'consultationFee': consultationFee,
        'licenseNumber': licenseNumber,
        'clinicAddress': clinicAddress,
        'pincode': pincode,
        'city': city,
        'state': state,
        'district': district,
        'districtId': districtId,
        'accountStatus': accountStatus,
        'associatedClinics': associatedClinics,
        'bio': bio,
        'languages': languages,
        'latitude': latitude,
        'longitude': longitude,
        'onlineConsultationEnabled': onlineConsultationEnabled,
        'online_consultation_enabled': onlineConsultationEnabled,
        'inPersonConsultationEnabled': inPersonConsultationEnabled,
        'in_person_consultation_enabled': inPersonConsultationEnabled,
        'procedureFees': procedureFees,
        'photoBase64': photoBytes != null ? base64Encode(photoBytes!) : null,
        'profileImageUrl': profileImageUrl,
      };

  static String? normalizeStoragePhotoUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty || value.toLowerCase() == 'null') return null;
    final activeBase = ApiConstants.supabaseUrl.replaceAll(RegExp(r'/+$'), '');
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value.replaceFirst(
        RegExp(
          r'^https?://ojinzcdldwugpnxrnjcq\.supabase\.co(?=/storage/)',
          caseSensitive: false,
        ),
        activeBase,
      );
    }
    if (value.startsWith('/storage/v1/')) {
      return '$activeBase$value';
    }
    if (value.startsWith('storage/v1/')) {
      return '$activeBase/$value';
    }
    final hasNoWhitespace = !RegExp(r'\s').hasMatch(value);
    final lower = value.toLowerCase();
    final hasImageExt = lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
    if (hasNoWhitespace &&
        !value.startsWith('data:') &&
        (lower.startsWith('dentaguru-storage/') ||
            (value.contains('/') && hasImageExt))) {
      final cleanObjectPath = lower.startsWith('dentaguru-storage/')
          ? value.substring('dentaguru-storage/'.length)
          : value.replaceFirst(RegExp(r'^/+'), '');
      if (cleanObjectPath.isNotEmpty) {
        return '$activeBase/storage/v1/object/public/dentaguru-storage/$cleanObjectPath';
      }
    }
    return null;
  }

  static ({Uint8List? bytes, String? url}) parseProfilePhoto(dynamic raw) {
    final value = (raw ?? '').toString().trim();
    if (value.isEmpty || value.toLowerCase() == 'null') {
      return (bytes: null, url: null);
    }
    final normalizedUrl = normalizeStoragePhotoUrl(value);
    if (normalizedUrl != null) {
      return (bytes: null, url: normalizedUrl);
    }
    if (value.length > 20) {
      try {
        final clean = value.contains(',') ? value.split(',').last.trim() : value;
        final decoded = base64Decode(clean);
        if (decoded.isNotEmpty) {
          return (bytes: decoded, url: null);
        }
      } catch (_) {}
    }
    return (bytes: null, url: null);
  }

  bool get hasProfileImage =>
      (photoBytes != null && photoBytes!.isNotEmpty) ||
      (profileImageUrl != null && profileImageUrl!.trim().isNotEmpty);

  /// Clean full display name with normalized `Dr. ` prefix (never duplicates `Dr. Dr.` or truncates).
  String get displayFullName => formatDoctorDisplayName(name);

  static String _combineNameParts(Map<dynamic, dynamic> map) {
    final first =
        (map['first_name'] ?? map['firstName'] ?? '').toString().trim();
    final middle =
        (map['middle_name'] ?? map['middleName'] ?? '').toString().trim();
    final last = (map['last_name'] ?? map['lastName'] ?? '').toString().trim();
    return [first, middle, last]
        .where((p) => p.isNotEmpty)
        .join(' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String formatDoctorDisplayName(String raw) {
    final collapsed = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return 'Doctor';
    final withoutPrefix = collapsed
        .replaceFirst(RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
        .trim();
    if (withoutPrefix.isEmpty || withoutPrefix.toLowerCase() == 'doctor') {
      return 'Doctor';
    }
    return 'Dr. $withoutPrefix';
  }

  static bool _isGenericDoctorName(String v) {
    final lower = v.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'doctor' ||
        lower == 'dr.' ||
        lower == 'dr. doctor' ||
        lower == 'dentist' ||
        lower == 'dr. dentist' ||
        lower == 'specialist' ||
        lower == 'medical doctor';
  }

  /// Resolves the most complete doctor full name from API/Supabase payloads,
  /// combining first/middle/last names when present and never falling back to a single partial word.
  static String resolveFullName(Map<dynamic, dynamic> json,
      {String fallback = ''}) {
    final rawUsers = json['users'] ?? json['user'];
    final Map<dynamic, dynamic> uMap = rawUsers is Map
        ? rawUsers
        : (rawUsers is List && rawUsers.isNotEmpty && rawUsers.first is Map
            ? rawUsers.first as Map
            : const {});

    Map<dynamic, dynamic> metaMap = const {};
    final devToken = uMap['device_token'] ?? json['device_token'];
    if (devToken is String && devToken.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(devToken);
        if (decoded is Map) metaMap = decoded;
      } catch (_) {}
    }

    final candidates = <String>[
      (json['full_name'] ?? json['fullName'] ?? '').toString(),
      (json['doctor_name'] ?? json['doctorName'] ?? json['dentist_name'] ?? '')
          .toString(),
      _combineNameParts(json),
      (json['name'] ?? '').toString(),
      (uMap['full_name'] ?? uMap['fullName'] ?? '').toString(),
      _combineNameParts(uMap),
      (uMap['name'] ?? '').toString(),
      (metaMap['fullName'] ?? metaMap['full_name'] ?? '').toString(),
      _combineNameParts(metaMap),
      (metaMap['name'] ?? '').toString(),
      fallback,
    ];

    String best = '';
    for (final raw in candidates) {
      final clean = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (clean.isEmpty || _isGenericDoctorName(clean)) continue;
      if (best.isEmpty) {
        best = clean;
      } else {
        final cleanWords = clean
            .replaceFirst(
                RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .length;
        final bestWords = best
            .replaceFirst(
                RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .length;
        if (cleanWords > bestWords ||
            (cleanWords == bestWords && clean.length > best.length)) {
          best = clean;
        }
      }
    }

    if (best.isEmpty) {
      final rawFallback =
          (json['name'] ?? uMap['name'] ?? fallback).toString().trim();
      return rawFallback.isNotEmpty ? formatDoctorDisplayName(rawFallback) : '';
    }
    return formatDoctorDisplayName(best);
  }

  factory DoctorModel.fromJson(Map<String, dynamic> json) {
    final rawUsers = json['users'] ?? json['user'];
    final Map<dynamic, dynamic> uMap = rawUsers is Map
        ? rawUsers
        : (rawUsers is List && rawUsers.isNotEmpty && rawUsers.first is Map
            ? rawUsers.first as Map
            : const {});
    final rawClinics = json['clinics'] ?? json['clinic'];
    final Map<dynamic, dynamic> cMap = rawClinics is Map
        ? rawClinics
        : (rawClinics is List &&
                rawClinics.isNotEmpty &&
                rawClinics.first is Map
            ? rawClinics.first as Map
            : const {});

    String firstNonEmpty(List<dynamic> candidates) {
      for (final item in candidates) {
        final s = (item ?? '').toString().trim();
        if (s.isNotEmpty && s.toLowerCase() != 'null') return s;
      }
      return '';
    }

    final parsedAssociatedClinics =
        parseAssociatedClinics(json['associatedClinics']);
    final Map<String, String> firstAssoc = parsedAssociatedClinics.isNotEmpty
        ? parsedAssociatedClinics.first
        : const <String, String>{};

    final parsedPhoto = parseProfilePhoto(
      firstNonEmpty([
        json['photoBase64'],
        json['profileImageUrl'],
        json['profile_image_url'],
        json['profilePhoto'],
        json['profile_photo'],
        json['photoUrl'],
        json['avatar_url'],
        uMap['profile_image_url'],
        uMap['avatar_url'],
        uMap['biometric_token'],
      ]),
    );
    final Uint8List? bytes = parsedPhoto.bytes;
    final String? photoUrl = parsedPhoto.url ??
        normalizeStoragePhotoUrl(
          firstNonEmpty([
            json['profileImageUrl'],
            json['profile_image_url'],
            json['photoUrl'],
            json['avatar_url'],
          ]),
        );
    Map<String, String> pFees = {};
    if (json['procedureFees'] != null && json['procedureFees'] is Map) {
      (json['procedureFees'] as Map)
          .forEach((k, v) => pFees[k.toString()] = v.toString());
    }

    List<String> parsedLanguages = ['English'];
    final rawLangs = json['languages'] ?? uMap['languages'];
    if (rawLangs != null) {
      if (rawLangs is List) {
        parsedLanguages = rawLangs
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
      } else if (rawLangs is String && rawLangs.trim().isNotEmpty) {
        parsedLanguages = rawLangs
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }
    if (parsedLanguages.isEmpty) {
      parsedLanguages = ['English'];
    }

    final parsedSpecialty =
        (json['specialty'] ?? json['speciality'] ?? '').toString();
    final parsedQual = (json['qualification'] ?? json['qualifications'] ?? '')
        .toString()
        .trim();
    final parsedModes = parseConsultationModes(json);

    final parsedClinicPhone =
        (json['clinicPhone'] ?? json['clinic_phone'] ?? '').toString().trim();
    final parsedClinicCc = (json['clinicPhoneCountryCode'] ??
            json['clinic_phone_country_code'] ??
            '+91')
        .toString()
        .trim();
    final parsedPersonalPhone =
        (json['personalPhone'] ?? json['personal_phone'] ?? '')
            .toString()
            .trim();
    final parsedPersonalCc = (json['personalPhoneCountryCode'] ??
            json['personal_phone_country_code'] ??
            '+91')
        .toString()
        .trim();
    final parsedClinicFormatted = (json['clinicPhoneFormatted'] ??
            (parsedClinicPhone.isNotEmpty
                ? '${parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91'} $parsedClinicPhone'
                : (json['phone'] ?? '')))
        .toString()
        .trim();
    final parsedSameFlag = json['useSameContactNumber'] == true ||
        json['use_same_contact_number'] == true;
    final parsedCanViewPersonal =
        json['canViewPersonalPhone'] == true || parsedPersonalPhone.isNotEmpty;

    return DoctorModel(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      userId:
          (json['userId'] ?? json['user_id'] ?? uMap['id'] ?? '').toString(),
      clinicId: firstNonEmpty([
        json['clinicId'],
        json['clinic_id'],
        cMap['id'],
        firstAssoc['clinicId'],
      ]),
      name: DoctorModel.resolveFullName(json),
      specialty: parsedSpecialty,
      department: (json['department'] ?? '').toString().trim(),
      qualification: parsedQual.isNotEmpty
          ? parsedQual
          : (parsedSpecialty.isNotEmpty
              ? MedicalSpecialtyModel.getDefaultQualificationForSpecialty(
                  parsedSpecialty)
              : ''),
      experienceYears: int.tryParse(
              (json['experienceYears'] ?? json['experience_years'] ?? '0')
                  .toString()) ??
          0,
      rating: ((json['reviewCount'] ?? json['reviews_count'] ?? 0) as num) > 0
          ? ((json['rating'] ?? 0.0) as num).toDouble()
          : 0.0,
      reviewCount: int.tryParse(
              (json['reviewCount'] ?? json['reviews_count'] ?? '0')
                  .toString()) ??
          0,
      clinicName: firstNonEmpty([
        json['clinicName'],
        json['clinic_name'],
        cMap['clinic_name'],
        firstAssoc['clinicName'],
      ]),
      phone: parsedClinicFormatted,
      personalPhone: parsedPersonalPhone,
      personalPhoneCountryCode:
          parsedPersonalCc.isNotEmpty ? parsedPersonalCc : '+91',
      clinicPhone: parsedClinicPhone,
      clinicPhoneCountryCode:
          parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91',
      useSameContactNumber: parsedSameFlag,
      canViewPersonalPhone: parsedCanViewPersonal,
      email: DoctorModel.sanitizeDisplayEmail(
          json['email'] ?? uMap['email'] ?? ''),
      status: json['isAvailable'] == false
          ? 'Unavailable'
          : (json['status'] ??
                  json['availabilityStatus'] ??
                  json['availability_status'] ??
                  'Available')
              .toString()
              .trim(),
      onlineStatus:
          (json['onlineStatus'] ?? json['online_status'] ?? '').toString(),
      verificationStatus: json['isApproved'] == false
          ? 'PENDING_VERIFICATION'
          : (json['verification_status'] ??
                  json['verificationStatus'] ??
                  'VERIFIED')
              .toString(),
      nextAvailableSlots: List<String>.from(json['nextAvailableSlots'] ?? []),
      consultationFee:
          (json['consultationFee'] ?? json['consultation_fee'] ?? '')
              .toString(),
      licenseNumber:
          (json['licenseNumber'] ?? json['license_number'] ?? '').toString(),
      photoBytes: bytes,
      profileImageUrl: photoUrl,
      clinicAddress: firstNonEmpty([
        json['clinicAddress'],
        json['clinic_address'],
        json['location'],
        cMap['location'],
        firstAssoc['clinicAddress'],
      ]),
      pincode: firstNonEmpty([
        json['pincode'],
        json['postal_code'],
        cMap['pincode'],
        uMap['pincode'],
        firstAssoc['pincode'],
      ]),
      city: firstNonEmpty([
        json['city'],
        cMap['city'],
        uMap['city'],
        firstAssoc['city'],
      ]),
      state: firstNonEmpty([
        json['state'],
        cMap['state'],
        uMap['state'],
      ]),
      district: firstNonEmpty([
        json['district'],
        json['district_name'],
        cMap['district'],
        uMap['district'],
        firstAssoc['district'],
      ]),
      districtId: firstNonEmpty([
        json['districtId'],
        json['district_id'],
        cMap['district_id'],
        uMap['district_id'],
      ]),
      bio: (json['bio'] ??
              json['about'] ??
              json['description'] ??
              uMap['bio'] ??
              '')
          .toString(),
      languages: parsedLanguages,
      latitude: (json['latitude'] ??
                  json['lat'] ??
                  cMap['latitude'] ??
                  uMap['latitude']) !=
              null
          ? double.tryParse((json['latitude'] ??
                  json['lat'] ??
                  cMap['latitude'] ??
                  uMap['latitude'])
              .toString())
          : null,
      longitude: (json['longitude'] ??
                  json['lng'] ??
                  cMap['longitude'] ??
                  uMap['longitude']) !=
              null
          ? double.tryParse((json['longitude'] ??
                  json['lng'] ??
                  cMap['longitude'] ??
                  uMap['longitude'])
              .toString())
          : null,
      placeId: firstNonEmpty([
        json['placeId'],
        json['place_id'],
        cMap['place_id'],
        cMap['placeId'],
        uMap['placeId'],
        uMap['place_id'],
      ]),
      mapsUrl: firstNonEmpty([
        json['mapsUrl'],
        json['maps_url'],
        json['googleMapsUrl'],
        json['google_maps_url'],
        cMap['mapsUrl'],
        cMap['maps_url'],
        cMap['google_maps_url'],
        uMap['mapsUrl'],
        uMap['maps_url'],
        uMap['googleMapsUrl'],
        ClinicDirectionsHelper.extractSavedMapsUrl(
          placeId: firstNonEmpty([
            json['placeId'],
            json['place_id'],
            cMap['place_id'],
            cMap['placeId'],
            uMap['placeId'],
            uMap['place_id'],
          ]),
        ),
      ]),
      onlineConsultationEnabled: parsedModes.online,
      inPersonConsultationEnabled: parsedModes.inPerson,
      isDeleted: json['is_deleted'] == true ||
          json['isDeleted'] == true ||
          uMap['is_deleted'] == true ||
          uMap['isDeleted'] == true,
      accountStatus: firstNonEmpty([
        json['accountStatus'],
        json['account_status'],
        uMap['status'],
        'ACTIVE',
      ]).toUpperCase(),
      associatedClinics: parsedAssociatedClinics,
      procedureFees: pFees.isNotEmpty ? pFees : null,
    );
  }

  static List<Map<String, String>> parseAssociatedClinics(dynamic raw) {
    if (raw is! List) return const [];
    final out = <Map<String, String>>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final cStatus = (item['status'] ?? '').toString().trim().toUpperCase();
      if (cStatus == 'REMOVED' || cStatus == 'DELETED' || cStatus == 'INACTIVE') {
        continue;
      }
      final cid = (item['clinicId'] ?? item['clinic_id'] ?? item['id'] ?? '')
          .toString()
          .trim();
      final cname =
          (item['clinicName'] ?? item['clinic_name'] ?? '').toString().trim();
      final cphone =
          (item['phone'] ?? item['clinicPhone'] ?? item['clinic_phone'] ?? '')
              .toString()
              .trim();
      final ccity = (item['city'] ?? '').toString().trim();
      final cpin =
          (item['pincode'] ?? item['postal_code'] ?? '').toString().trim();
      final cdist =
          (item['district'] ?? item['district_name'] ?? '').toString().trim();
      final caddr = (item['clinicAddress'] ??
              item['clinic_address'] ??
              item['location'] ??
              '')
          .toString()
          .trim();
      if (cname.isEmpty) continue;
      final key = cid.isNotEmpty ? cid : cname.toLowerCase();
      if (!seen.add(key)) continue;
      out.add({
        'clinicId': cid,
        'clinicName': cname,
        'phone': cphone,
        'city': ccity,
        'pincode': cpin,
        'district': cdist,
        'clinicAddress': caddr,
      });
    }
    return out;
  }

  /// Resolves all associated clinics (single or multiple) with their registered clinic contact numbers,
  /// enriching any missing phone/pincode/city/address from [knownClinics] strictly by matching clinic ID
  /// (or exact clinic name when clinic ID is absent). Never uses the doctor's personal phone.
  List<Map<String, String>> resolveAssociatedClinicContacts(
      List<ClinicModel> knownClinics) {
    String formatPhone(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return '';
      if (clean.startsWith('+')) return clean;
      final digits = clean.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length == 10) return '+91 $digits';
      if (digits.length == 12 && digits.startsWith('91')) {
        return '+91 ${digits.substring(2)}';
      }
      return clean;
    }

    ClinicModel? findMatchingClinic(String cid, String cname) {
      final cleanCid = cid.trim();
      final cleanName = cname.trim().toLowerCase();
      if (cleanCid.isNotEmpty) {
        for (final c in knownClinics) {
          if (c.id.trim() == cleanCid || c.userId.trim() == cleanCid) {
            return c;
          }
        }
      }
      if (cleanCid.isEmpty && cleanName.isNotEmpty) {
        for (final c in knownClinics) {
          if (c.clinicName.trim().toLowerCase() == cleanName) {
            return c;
          }
        }
      }
      return null;
    }

    if (associatedClinics.isNotEmpty) {
      return associatedClinics.map((entry) {
        final cid = entry['clinicId'] ?? '';
        final cname = entry['clinicName'] ?? '';
        final matched = findMatchingClinic(cid, cname);
        final rawPhone = (entry['phone'] ?? '').trim();
        final resolvedPhone = rawPhone.isNotEmpty
            ? formatPhone(rawPhone)
            : (matched != null && matched.phone.trim().isNotEmpty
                ? formatPhone(matched.phone)
                : '');
        final resolvedCity = (entry['city'] ?? '').trim().isNotEmpty
            ? (entry['city'] ?? '').trim()
            : (matched?.city.trim() ?? '');
        final resolvedPin = (entry['pincode'] ?? '').trim().isNotEmpty
            ? (entry['pincode'] ?? '').trim()
            : (matched?.pincode.trim() ?? '');
        final resolvedDist = (entry['district'] ?? '').trim().isNotEmpty
            ? (entry['district'] ?? '').trim()
            : (matched?.district.trim() ?? '');
        final resolvedAddr = (entry['clinicAddress'] ?? '').trim().isNotEmpty
            ? (entry['clinicAddress'] ?? '').trim()
            : (matched?.displayAddress.trim() ?? '');
        return {
          ...entry,
          if (cid.isEmpty && matched != null && matched.id.trim().isNotEmpty)
            'clinicId': matched.id.trim(),
          'phone': resolvedPhone,
          'city': resolvedCity,
          'pincode': resolvedPin,
          'district': resolvedDist,
          'clinicAddress': resolvedAddr,
        };
      }).toList();
    }

    final primaryName = clinicName.trim();
    if (primaryName.isEmpty) return const [];
    final matched = findMatchingClinic(clinicId, primaryName);
    final fromClinicPhone =
        (matched != null && matched.phone.trim().isNotEmpty)
            ? formatPhone(matched.phone)
            : '';
    final effectivePhone = fromClinicPhone.isNotEmpty
        ? fromClinicPhone
        : formattedClinicContact.trim();
    return [
      {
        'clinicId': clinicId.trim().isNotEmpty
            ? clinicId.trim()
            : (matched?.id.trim() ?? ''),
        'clinicName': primaryName,
        'phone': effectivePhone,
        'city': city.trim().isNotEmpty
            ? city.trim()
            : (matched?.city.trim() ?? ''),
        'pincode': pincode.trim().isNotEmpty
            ? pincode.trim()
            : (matched?.pincode.trim() ?? ''),
        'district': district.trim().isNotEmpty
            ? district.trim()
            : (matched?.district.trim() ?? ''),
        'clinicAddress': clinicAddress.trim().isNotEmpty
            ? clinicAddress.trim()
            : (matched?.displayAddress.trim() ?? ''),
      },
    ];
  }

  int getLocationMatchTier(
      String targetState, String targetCity, String targetPincode) {
    final tState = targetState.trim().toLowerCase();
    final tCity = targetCity.trim().toLowerCase();
    final tPin = targetPincode.trim();

    final dState = state.trim().toLowerCase();
    final dCity = city.trim().toLowerCase();
    final dPin = pincode.trim();

    if (tPin.isNotEmpty && dPin.isNotEmpty && tPin == dPin) {
      return 1; // Tier 1: Same Pincode
    }

    if (tPin.isNotEmpty &&
        dPin.isNotEmpty &&
        RegExp(r'^\d+$').hasMatch(tPin) &&
        RegExp(r'^\d+$').hasMatch(dPin)) {
      final diff = (int.parse(tPin) - int.parse(dPin)).abs();
      if (diff <= 5) return 2; // Tier 2: Nearby Pincode
    }

    if (tCity.isNotEmpty &&
        dCity.isNotEmpty &&
        (tCity == dCity || dCity.contains(tCity) || tCity.contains(dCity))) {
      return 3; // Tier 3: Same City
    }

    if (tState.isNotEmpty &&
        dState.isNotEmpty &&
        (tState == dState ||
            dState.contains(tState) ||
            tState.contains(dState))) {
      return 5; // Tier 5: Same State
    }

    return 6; // Tier 6: Other Location
  }

  String getLocationBadgeText(
      String targetState, String targetCity, String targetPincode) {
    final tier = getLocationMatchTier(targetState, targetCity, targetPincode);
    switch (tier) {
      case 1:
        return '✅ Same Pincode – Best Match';
      case 2:
      case 3:
        return '🟢 Same City';
      default:
        return '📍 Other Location';
    }
  }
}

/// Model representing logged-in patient profile details
class PatientProfile {
  String id;
  String name;
  String email;
  String phone;
  String age;
  String gender;
  String bloodGroup;
  String emergencyContact;
  String address;
  String city;
  String state;
  String pincode;
  String? districtId;
  String? district;
  String? districtIdentificationStatus;
  double? latitude;
  double? longitude;
  List<String> languages;
  Uint8List? photoBytes;
  String? profileImageUrl;
  bool isDeleted;
  String accountStatus;
  DateTime? createdAt;
  DateTime? updatedAt;
  String trackingStatus;
  String? assignedDoctorId;
  String? assignedDoctorName;
  String? assignedDoctorSpecialty;
  String? latestAppointmentStatus;
  DateTime? latestAppointmentDate;
  int totalAppointments;
  DateTime? latestActivityAt;
  String? latestActivitySummary;

  static const Set<String> _deletedStatuses = {
    'DELETED',
    'PERMANENTLY_DELETED',
    'SOFT_DELETED',
    'ACCOUNT_DELETED',
    'REMOVED',
    'PURGED',
  };

  bool get isAccountDeleted =>
      isDeleted ||
      _deletedStatuses.contains(accountStatus.trim().toUpperCase());

  PatientProfile({
    this.id = '',
    this.name = '',
    this.email = '',
    this.phone = '',
    this.age = '',
    this.gender = '',
    this.bloodGroup = '',
    this.emergencyContact = '',
    this.address = '',
    this.city = '',
    this.state = '',
    this.pincode = '',
    this.districtId,
    this.district,
    this.districtIdentificationStatus,
    this.latitude,
    this.longitude,
    this.languages = const [],
    this.photoBytes,
    this.profileImageUrl,
    this.isDeleted = false,
    this.accountStatus = 'ACTIVE',
    this.createdAt,
    this.updatedAt,
    this.trackingStatus = 'Registered',
    this.assignedDoctorId,
    this.assignedDoctorName,
    this.assignedDoctorSpecialty,
    this.latestAppointmentStatus,
    this.latestAppointmentDate,
    this.totalAppointments = 0,
    this.latestActivityAt,
    this.latestActivitySummary,
  });

  static String cleanString(dynamic value) {
    final s = (value ?? '').toString().trim();
    return s.toLowerCase() == 'null' ? '' : s;
  }

  static String _cleanString(dynamic value) => cleanString(value);

  static ({Uint8List? bytes, String? url}) parseProfilePhoto(dynamic raw) {
    final str = _cleanString(raw);
    if (str.isEmpty) return (bytes: null, url: null);
    final normalizedUrl = DoctorModel.normalizeStoragePhotoUrl(str);
    if (normalizedUrl != null) {
      return (bytes: null, url: normalizedUrl);
    }
    if (str.length > 20) {
      try {
        final cleanBase64 =
            str.contains(',') ? str.split(',').last.trim() : str;
        final decoded = base64Decode(cleanBase64);
        if (decoded.isNotEmpty) {
          return (bytes: decoded, url: null);
        }
      } catch (_) {}
    }
    return (bytes: null, url: null);
  }

  bool get hasProfileImage =>
      (photoBytes != null && photoBytes!.isNotEmpty) ||
      (profileImageUrl != null &&
          profileImageUrl!.trim().isNotEmpty &&
          profileImageUrl!.trim().toLowerCase() != 'null');

  bool get hasValidPincode => RegExp(r'^\d{6}$').hasMatch(pincode.trim());

  bool get hasValidAge {
    final trimmed = age.trim();
    if (trimmed.isEmpty || !RegExp(r'^\d+$').hasMatch(trimmed)) return false;
    final parsed = int.tryParse(trimmed);
    return parsed != null && parsed >= 1 && parsed <= 120;
  }

  bool get hasValidGender {
    final trimmed = gender.trim();
    return trimmed.isNotEmpty && trimmed.toLowerCase() != 'null';
  }

  bool get hasValidFullName {
    final trimmed = name.trim();
    return trimmed.isNotEmpty &&
        trimmed.toLowerCase() != 'patient' &&
        trimmed.toLowerCase() != 'null' &&
        !trimmed.toLowerCase().startsWith('user_');
  }

  bool get hasValidAddress {
    final trimmed = address.trim();
    return trimmed.isNotEmpty && trimmed.toLowerCase() != 'null';
  }

  static const String languageNotProvidedLabel = 'Not Provided';

  static const Set<String> _placeholderLanguages = {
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

  /// Parses patient preferred language(s) from a List or delimited String without ever
  /// inventing or assuming a default language (returns empty list if none provided).
  static List<String> parseLanguages(dynamic raw, {dynamic preferredFallback}) {
    final collected = <String>[];
    void addFrom(dynamic input) {
      if (input == null) return;
      if (input is List) {
        for (final item in input) {
          addFrom(item);
        }
      } else {
        final s = input.toString().trim();
        if (s.isEmpty || _placeholderLanguages.contains(s.toLowerCase())) {
          return;
        }
        for (final part in s.split(RegExp(r'[,;/|]+'))) {
          final clean = part.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (clean.isEmpty) continue;
          if (_placeholderLanguages.contains(clean.toLowerCase())) continue;
          collected.add(clean);
        }
      }
    }

    addFrom(raw);
    if (collected.isEmpty) {
      addFrom(preferredFallback);
    }

    final seen = <String>{};
    final unique = <String>[];
    for (final lang in collected) {
      final lower = lang.toLowerCase();
      if (seen.add(lower)) {
        unique.add(lang);
      }
    }
    return unique;
  }

  List<String> get cleanLanguages => parseLanguages(languages);

  bool get hasPreferredLanguage => cleanLanguages.isNotEmpty;

  String get displayPreferredLanguage => cleanLanguages.isNotEmpty
      ? cleanLanguages.join(', ')
      : languageNotProvidedLabel;

  bool get hasValidLanguages => cleanLanguages.isNotEmpty;

  bool get hasValidBloodGroup {
    final trimmed = bloodGroup.trim();
    return trimmed.isNotEmpty && trimmed.toLowerCase() != 'null';
  }

  bool get isProfileComplete {
    if (PatientProfileRequirementsConfig.requireProfileImage &&
        !hasProfileImage) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requirePincode && !hasValidPincode) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requireAge && !hasValidAge) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requireGender && !hasValidGender) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requireFullName && !hasValidFullName) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requireAddress && !hasValidAddress) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requirePreferredLanguage &&
        !hasValidLanguages) {
      return false;
    }
    if (PatientProfileRequirementsConfig.requireBloodGroup &&
        !hasValidBloodGroup) {
      return false;
    }
    return true;
  }

  List<String> get missingRequiredProfileFields => <String>[
        if (PatientProfileRequirementsConfig.requireProfileImage &&
            !hasProfileImage)
          'Profile image',
        if (PatientProfileRequirementsConfig.requireFullName &&
            !hasValidFullName)
          'Full name',
        if (PatientProfileRequirementsConfig.requireAddress && !hasValidAddress)
          'Address',
        if (PatientProfileRequirementsConfig.requirePincode && !hasValidPincode)
          'Pincode',
        if (PatientProfileRequirementsConfig.requirePreferredLanguage &&
            !hasValidLanguages)
          'Preferred language',
        if (PatientProfileRequirementsConfig.requireAge && !hasValidAge) 'Age',
        if (PatientProfileRequirementsConfig.requireGender && !hasValidGender)
          'Gender',
        if (PatientProfileRequirementsConfig.requireBloodGroup &&
            !hasValidBloodGroup)
          'Blood group',
      ];

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'phone': phone,
        'age': age,
        'gender': gender,
        'bloodGroup': bloodGroup,
        'emergencyContact': emergencyContact,
        'address': address,
        'city': city,
        'state': state,
        'pincode': pincode,
        'districtId': districtId,
        'district_id': districtId,
        'district': district,
        'district_identification_status': districtIdentificationStatus,
        'languages': languages,
        'photoBase64': photoBytes != null ? base64Encode(photoBytes!) : null,
        'profileImageUrl': profileImageUrl,
      };

  factory PatientProfile.fromJson(Map<String, dynamic> json) {
    final parsedPhoto = parseProfilePhoto(
      json['photoBase64'] ??
          json['profilePhoto'] ??
          json['profileImageUrl'] ??
          json['profile_image_url'] ??
          json['photoUrl'] ??
          json['avatar_url'] ??
          json['biometric_token'],
    );
    final explicitUrl = DoctorModel.normalizeStoragePhotoUrl(
          _cleanString(
            json['profileImageUrl'] ??
                json['profile_image_url'] ??
                json['photoUrl'] ??
                json['avatar_url'],
          ),
        ) ??
        '';

    final parsedLangs = parseLanguages(
      json['languages'],
      preferredFallback:
          json['preferredLanguage'] ?? json['preferred_language'],
    );

    final rawDistrictId =
        _cleanString(json['districtId'] ?? json['district_id']);
    final rawDistrict = _cleanString(json['district'] ?? json['district_name']);
    final rawDistStatus = _cleanString(
      json['districtIdentificationStatus'] ??
          json['district_identification_status'],
    );

    return PatientProfile(
      id: _cleanString(json['id']),
      name: _cleanString(json['name']),
      email: _cleanString(json['email']),
      phone: _cleanString(json['phone']),
      age: _cleanString(json['age'] ?? json['patient_age']),
      gender: _cleanString(json['gender']),
      bloodGroup: _cleanString(json['bloodGroup'] ?? json['blood_group']),
      emergencyContact:
          _cleanString(json['emergencyContact'] ?? json['emergency_contact']),
      address: _cleanString(json['address'] ?? json['location']),
      city: _cleanString(json['city']),
      state: _cleanString(json['state']),
      pincode: _cleanString(json['pincode'] ?? json['postal_code']),
      districtId: rawDistrictId.isNotEmpty ? rawDistrictId : null,
      district: rawDistrict.isNotEmpty ? rawDistrict : null,
      districtIdentificationStatus:
          rawDistStatus.isNotEmpty ? rawDistStatus : null,
      languages: parsedLangs,
      photoBytes: parsedPhoto.bytes,
      profileImageUrl: explicitUrl.isNotEmpty ? explicitUrl : parsedPhoto.url,
    );
  }
}

/// Model representing a dental problem submitted by a patient for admin review
class PatientConsultationRequest {
  final String id;
  String? patientId;
  String patientName;
  String patientPhone;
  List<String> patientLanguages;
  final String problemCategory;
  final String problemDescription;
  final String symptoms;
  final String preferredLocation;
  final List<String> attachments;
  final String severity; // 'Mild', 'Moderate', 'Severe'
  final DateTime submittedAt;
  String
      status; // 'PENDING_ADMIN_REVIEW', 'DENTIST_SUGGESTED', 'APPOINTMENT_REQUESTED', 'CONFIRMED', 'REJECTED', 'RESCHEDULED', 'COMPLETED'
  String? assignedDoctorId;
  String? assignedDoctorName;
  String? assignedDoctorSpecialty;
  String? assignedDoctorClinic;
  String? clinicId;
  String?
      clinicPhone; // Strictly public clinic contact number (never doctor personal phone)
  String? assignedDoctorPhone;
  String? assignedDoctorFee;
  String? preferredDoctorId;
  String? preferredDoctorName;
  String? preferredDoctorClinic;
  String? confirmedTimeSlot;
  String? confirmedDate;
  String? adminNotes;
  bool whatsappNotificationSent;
  final String state;
  final String district;
  final String? districtId;
  final String city;
  final String pincode;
  final double? latitude;
  final double? longitude;
  // Smart Hybrid Scheduling Metadata
  String? consultationMode;
  String? scheduledEndTime;
  String? bufferEndTime;
  int? durationMinutes;
  int? bufferMinutes;
  String? actualStartAt;
  String? actualEndAt;
  int delayMinutes;
  String? estimatedStartTime;
  String? rescheduleRequestStatus;
  String? rescheduleRequestedDate;
  String? rescheduleRequestedSlot;
  String? rescheduleRequestReason;
  String? patientDelayChoice;

  PatientConsultationRequest({
    required this.id,
    this.patientId,
    required this.patientName,
    required this.patientPhone,
    this.patientLanguages = const [],
    required this.problemCategory,
    required this.problemDescription,
    this.symptoms = '',
    this.preferredLocation = '',
    this.state = '',
    this.district = '',
    this.districtId,
    this.city = '',
    this.pincode = '',
    this.latitude,
    this.longitude,
    this.attachments = const [],
    required this.severity,
    required this.submittedAt,
    this.status = 'PENDING_ADMIN_REVIEW',
    this.assignedDoctorId,
    this.assignedDoctorName,
    this.assignedDoctorSpecialty,
    this.assignedDoctorClinic,
    this.clinicId,
    this.clinicPhone,
    this.assignedDoctorPhone,
    this.assignedDoctorFee,
    this.preferredDoctorId,
    this.preferredDoctorName,
    this.preferredDoctorClinic,
    this.confirmedTimeSlot,
    this.confirmedDate,
    this.adminNotes,
    this.whatsappNotificationSent = false,
    this.consultationMode,
    this.scheduledEndTime,
    this.bufferEndTime,
    this.durationMinutes,
    this.bufferMinutes,
    this.actualStartAt,
    this.actualEndAt,
    this.delayMinutes = 0,
    this.estimatedStartTime,
    this.rescheduleRequestStatus,
    this.rescheduleRequestedDate,
    this.rescheduleRequestedSlot,
    this.rescheduleRequestReason,
    this.patientDelayChoice,
  });

  List<String> get cleanPatientLanguages =>
      PatientProfile.parseLanguages(patientLanguages);

  /// Resolves the patient's actual preferred language(s) strictly from the patient's
  /// own data (never from the doctor, never assuming a default).
  String getDisplayPatientPreferredLanguage(
    List<PatientProfile> allPatients, {
    List<PatientProfile> doctorOwnedPatients = const [],
  }) {
    final direct = cleanPatientLanguages;
    final cleanPid = (patientId ?? '').trim();
    final reqDigits = patientPhone.replaceAll(RegExp(r'\D'), '');
    final reqPhone10 = reqDigits.length >= 10
        ? reqDigits.substring(reqDigits.length - 10)
        : reqDigits;
    final nameLower = patientName.trim().toLowerCase();

    PatientProfile? findMatch(List<PatientProfile> pool) {
      if (cleanPid.isNotEmpty) {
        for (final p in pool) {
          if (p.id.trim() == cleanPid) return p;
        }
      }
      if (reqPhone10.length >= 10) {
        for (final p in pool) {
          final pd = p.phone.replaceAll(RegExp(r'\D'), '');
          final p10 = pd.length >= 10 ? pd.substring(pd.length - 10) : pd;
          if (p10 == reqPhone10) return p;
        }
      }
      if (nameLower.isNotEmpty && nameLower != 'patient') {
        for (final p in pool) {
          if (p.name.trim().toLowerCase() == nameLower) return p;
        }
      }
      return null;
    }

    // Prefer fresh patient profile matched by ID/phone from doctorOwnedPatients, then direct request payload, then allPatients
    final ownedMatch = findMatch(doctorOwnedPatients);
    if (ownedMatch != null && ownedMatch.hasPreferredLanguage) {
      return ownedMatch.displayPreferredLanguage;
    }
    if (direct.isNotEmpty) {
      return direct.join(', ');
    }
    final allMatch = findMatch(allPatients);
    if (allMatch != null && allMatch.hasPreferredLanguage) {
      return allMatch.displayPreferredLanguage;
    }
    return PatientProfile.languageNotProvidedLabel;
  }

  String getDisplayCity(List<PatientProfile> allPatients) {
    if (city.trim().isNotEmpty) return city.trim();
    if (allPatients.isNotEmpty) {
      final match = allPatients.firstWhere(
        (p) =>
            (patientId != null && patientId!.isNotEmpty && p.id == patientId) ||
            (p.name.isNotEmpty &&
                patientName.isNotEmpty &&
                p.name.trim().toLowerCase() ==
                    patientName.trim().toLowerCase()) ||
            (p.phone.isNotEmpty &&
                patientPhone.isNotEmpty &&
                p.phone.trim() == patientPhone.trim()),
        orElse: () => PatientProfile(),
      );
      if (match.city.trim().isNotEmpty) return match.city.trim();
    }
    return 'Not Available';
  }

  String getDisplayPincode(List<PatientProfile> allPatients) {
    if (pincode.trim().isNotEmpty) return pincode.trim();
    if (allPatients.isNotEmpty) {
      final match = allPatients.firstWhere(
        (p) =>
            (patientId != null && patientId!.isNotEmpty && p.id == patientId) ||
            (p.name.isNotEmpty &&
                patientName.isNotEmpty &&
                p.name.trim().toLowerCase() ==
                    patientName.trim().toLowerCase()) ||
            (p.phone.isNotEmpty &&
                patientPhone.isNotEmpty &&
                p.phone.trim() == patientPhone.trim()),
        orElse: () => PatientProfile(),
      );
      if (match.pincode.trim().isNotEmpty) return match.pincode.trim();
    }
    return '';
  }

  String get displayDoctorName {
    String? sanitize(String? value) {
      final cleaned = (value ?? '').trim();
      final lower = cleaned.toLowerCase();
      if (cleaned.isEmpty ||
          lower == 'null' ||
          lower == 'dr. specialist' ||
          lower == 'selected doctor') {
        return null;
      }
      return cleaned;
    }

    final assigned = sanitize(assignedDoctorName);
    if (assigned != null) return assigned;

    final lookupIds = <String>[
      if (assignedDoctorId != null && assignedDoctorId!.trim().isNotEmpty)
        assignedDoctorId!.trim(),
      if (preferredDoctorId != null && preferredDoctorId!.trim().isNotEmpty)
        preferredDoctorId!.trim(),
    ];

    for (final targetId in lookupIds) {
      final doc = PatientProblemService()
          .allDoctors
          .where(
            (d) =>
                d.id == targetId ||
                (d.userId.isNotEmpty && d.userId == targetId) ||
                (d.email.isNotEmpty &&
                    d.email.toLowerCase() == targetId.toLowerCase()) ||
                (d.name.isNotEmpty &&
                    targetId.toLowerCase().contains(
                          d.name
                              .replaceAll(
                                  RegExp(r'^Dr\.?\s*', caseSensitive: false),
                                  '')
                              .trim()
                              .toLowerCase(),
                        )),
          )
          .firstOrNull;
      final resolved = sanitize(doc?.name);
      if (resolved != null) return resolved;
    }

    final preferred = sanitize(preferredDoctorName);
    if (preferred != null) return preferred;

    return '';
  }

  String get displayDoctorSpecialty {
    if (assignedDoctorSpecialty != null &&
        assignedDoctorSpecialty!.trim().isNotEmpty &&
        assignedDoctorSpecialty != 'null' &&
        assignedDoctorSpecialty != 'Dental Specialist' &&
        assignedDoctorSpecialty != 'Medical Specialist') {
      return assignedDoctorSpecialty!;
    }
    if (assignedDoctorId != null && assignedDoctorId!.isNotEmpty) {
      final doc = PatientProblemService().allDoctors.firstWhere(
            (d) =>
                d.id == assignedDoctorId ||
                d.userId == assignedDoctorId ||
                d.email.toLowerCase() == assignedDoctorId!.toLowerCase() ||
                (d.name.isNotEmpty &&
                    assignedDoctorId!.toLowerCase().contains(
                        d.name.replaceAll('Dr. ', '').trim().toLowerCase())),
            orElse: () => DoctorModel(
                id: '',
                name: '',
                specialty: '',
                qualification: '',
                experienceYears: 0,
                rating: 0,
                reviewCount: 0,
                clinicName: '',
                phone: '',
                email: '',
                status: '',
                nextAvailableSlots: [],
                consultationFee: ''),
          );
      if (doc.specialty.isNotEmpty) return doc.specialty;
    }
    return '';
  }

  String get displayDoctorClinic {
    if (assignedDoctorClinic != null &&
        assignedDoctorClinic!.trim().isNotEmpty &&
        assignedDoctorClinic != 'null') {
      return assignedDoctorClinic!;
    }
    if (assignedDoctorId != null && assignedDoctorId!.isNotEmpty) {
      final doc = PatientProblemService().allDoctors.firstWhere(
            (d) =>
                d.id == assignedDoctorId ||
                d.userId == assignedDoctorId ||
                d.email.toLowerCase() == assignedDoctorId!.toLowerCase() ||
                (d.name.isNotEmpty &&
                    assignedDoctorId!.toLowerCase().contains(
                        d.name.replaceAll('Dr. ', '').trim().toLowerCase())),
            orElse: () => DoctorModel(
                id: '',
                name: '',
                specialty: '',
                qualification: '',
                experienceYears: 0,
                rating: 0,
                reviewCount: 0,
                clinicName: '',
                phone: '',
                email: '',
                status: '',
                nextAvailableSlots: [],
                consultationFee: ''),
          );
      if (doc.clinicName.isNotEmpty) return doc.clinicName;
    }
    return '';
  }

  /// Resolves the public Clinic Contact Number for this appointment.
  /// Strictly NEVER falls back to an individual doctor's private personal phone.
  String get displayClinicPhone {
    String cleanVal(String? raw) {
      final s = (raw ?? '').trim();
      if (s.isEmpty || s.toLowerCase() == 'null') return '';
      return s;
    }

    final direct = cleanVal(clinicPhone);
    if (direct.isNotEmpty) return direct;

    final doc = resolvedDoctor;
    if (doc != null && doc.hasClinicContact) {
      final docClinic = cleanVal(doc.formattedClinicContact);
      if (docClinic.isNotEmpty) return docClinic;
    }

    final targetClinic = displayDoctorClinic.trim().toLowerCase();
    if (targetClinic.isNotEmpty &&
        targetClinic != 'gs health practice' &&
        targetClinic != 'gs health clinic' &&
        targetClinic != 'independent practice') {
      for (final c in PatientProblemService().allClinics) {
        if (c.clinicName.trim().toLowerCase() == targetClinic) {
          final cp = cleanVal(c.phone);
          if (cp.isNotEmpty) return cp;
        }
      }
    }
    return '';
  }

  /// Resolves the matching registered [DoctorModel] from directory if available.
  DoctorModel? get resolvedDoctor {
    final docs = PatientProblemService().allDoctors;
    if (docs.isEmpty) return null;
    final candidateIds = <String>[
      if (assignedDoctorId != null && assignedDoctorId!.trim().isNotEmpty)
        assignedDoctorId!.trim(),
      if (preferredDoctorId != null && preferredDoctorId!.trim().isNotEmpty)
        preferredDoctorId!.trim(),
    ];
    for (final cid in candidateIds) {
      for (final d in docs) {
        if (d.id == cid || (d.userId.isNotEmpty && d.userId == cid)) {
          return d;
        }
      }
    }
    final targetName = (assignedDoctorName ?? preferredDoctorName ?? '')
        .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();
    if (targetName.isNotEmpty &&
        targetName != 'specialist' &&
        targetName != 'null') {
      for (final d in docs) {
        final cleanDoc = d.name
            .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
            .trim()
            .toLowerCase();
        if (cleanDoc.isNotEmpty && cleanDoc == targetName) {
          return d;
        }
      }
    }
    return null;
  }

  /// Returns real doctor consultation fee (empty string when unset; never invents dummy fees).
  String get displayConsultationFee {
    final direct = (assignedDoctorFee ?? '').trim();
    if (direct.isNotEmpty &&
        direct.toLowerCase() != 'null' &&
        direct != r'$75' &&
        direct != '75') {
      return direct;
    }
    final docFee = (resolvedDoctor?.consultationFee ?? '').trim();
    if (docFee.isNotEmpty &&
        docFee.toLowerCase() != 'null' &&
        docFee != r'$75' &&
        docFee != '75') {
      return docFee;
    }
    return '';
  }

  /// Determines consultation mode ('Online' vs 'In-Person') from real appointment/request attributes.
  String get displayConsultationMode {
    final explicit = (consultationMode ?? '').trim();
    if (explicit.isNotEmpty) {
      return BookingRulesConfig.normalizeConsultationMode(explicit);
    }
    final combined = [
      problemCategory,
      problemDescription,
      symptoms,
      preferredLocation,
      adminNotes ?? '',
    ].join(' ').toLowerCase();
    if (combined.contains('online') ||
        combined.contains('video') ||
        combined.contains('teleconsult') ||
        combined.contains('tele-consult') ||
        combined.contains('immediate consultation')) {
      return 'Online';
    }
    return 'In-Person';
  }

  /// Whether this request represents a patient referral
  bool get isReferral {
    final descLower = problemDescription.toLowerCase();
    if (descLower.startsWith('referral for ') ||
        descLower.contains('referral for ') ||
        descLower.startsWith('referral:')) {
      return true;
    }
    if (adminNotes != null && adminNotes!.contains('REFERRAL_PAYLOAD:')) {
      return true;
    }
    return false;
  }

  /// Extracts the clean clinical referral reason without raw JSON or wrapper text
  String get cleanReferralReason {
    // If adminNotes contains REFERRAL_PAYLOAD, check for clinical_complaint
    if (adminNotes != null && adminNotes!.contains('REFERRAL_PAYLOAD:')) {
      try {
        final jsonStr = adminNotes!.split('REFERRAL_PAYLOAD:').last.trim();
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map && decoded['clinical_complaint'] != null) {
          final complaint = decoded['clinical_complaint'].toString().trim();
          if (complaint.isNotEmpty) return complaint;
        }
      } catch (_) {}
    }
    // If problemDescription is formatted e.g. "Referral for suchi (9087654387): pain"
    if (problemDescription.contains(':')) {
      final afterColon =
          problemDescription.split(':').sublist(1).join(':').trim();
      if (afterColon.isNotEmpty) {
        return afterColon;
      }
    }
    if (problemDescription.toLowerCase().startsWith('referral for ')) {
      return problemDescription;
    }
    return problemDescription.isNotEmpty
        ? problemDescription
        : 'General consultation';
  }

  /// Sanitizes admin guidance or referral notes.
  /// Strictly removes raw JSON, internal payloads (REFERRAL_PAYLOAD:), and database IDs.
  /// Returns meaningful human instructions if present, or null.
  static String? sanitizeAdminGuidance(String? notes) {
    if (notes == null || notes.trim().isEmpty) return null;
    final text = notes.trim();

    // 1. If text contains REFERRAL_PAYLOAD:
    if (text.contains('REFERRAL_PAYLOAD:')) {
      final parts = text.split('REFERRAL_PAYLOAD:');
      final beforeText = parts.first.trim();
      final jsonStr = parts.last.trim();

      String? extractedInstruction;
      try {
        final decoded = jsonDecode(jsonStr);
        if (decoded is Map) {
          final possibleKeys = [
            'instructions',
            'instruction',
            'referral_instructions',
            'admin_notes',
            'adminNotes',
            'admin_guidance',
            'adminGuidance',
            'notes',
            'clinical_notes',
            'guidance',
            'special_instructions',
          ];
          for (final k in possibleKeys) {
            final val = decoded[k]?.toString().trim();
            if (val != null &&
                val.isNotEmpty &&
                !val.startsWith('{') &&
                !val.startsWith('[') &&
                !val.contains('REFERRAL_PAYLOAD:') &&
                !val.contains('referrer_id') &&
                !val.contains('referred_patient_id') &&
                !val.contains('referred_user_id')) {
              extractedInstruction = val;
              break;
            }
          }
        }
      } catch (_) {}

      if (beforeText.isNotEmpty &&
          !beforeText.startsWith('{') &&
          !beforeText.contains('REFERRAL_PAYLOAD:') &&
          !beforeText.contains('referrer_id')) {
        return extractedInstruction != null
            ? '$beforeText • $extractedInstruction'
            : beforeText;
      }
      return extractedInstruction;
    }

    // 2. If text is a raw serialized JSON object
    if (text.startsWith('{') && text.endsWith('}')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          final possibleKeys = [
            'instructions',
            'instruction',
            'referral_instructions',
            'admin_notes',
            'adminNotes',
            'admin_guidance',
            'adminGuidance',
            'notes',
            'clinical_notes',
            'guidance',
            'special_instructions',
          ];
          for (final k in possibleKeys) {
            final val = decoded[k]?.toString().trim();
            if (val != null &&
                val.isNotEmpty &&
                !val.startsWith('{') &&
                !val.startsWith('[') &&
                !val.contains('referrer_id') &&
                !val.contains('referred_patient_id') &&
                !val.contains('referred_user_id')) {
              return val;
            }
          }
          return null; // Suppress pure JSON without human instructions
        }
      } catch (_) {
        return null;
      }
    }

    // 3. If text contains technical database IDs or serialization markers, suppress it
    if (text.contains('referrer_id') ||
        text.contains('referred_user_id') ||
        text.contains('referred_patient_id') ||
        text.contains('"id":') ||
        text.startsWith('{"')) {
      return null;
    }

    // 4. Return clean human-readable text
    return text;
  }

  /// Clean admin guidance getter
  String? get cleanAdminGuidance => sanitizeAdminGuidance(adminNotes);

  /// Returns patient phone with strict authorization check and zero dummy fallback
  String getFormattedPatientPhone({required bool isAuthorized}) {
    final raw = patientPhone.trim();
    if (raw.isEmpty || raw == 'Not Provided' || raw == 'null') {
      return 'Phone not provided';
    }

    final digits = raw.replaceAll(RegExp(r'\D'), '');
    final cleanPhone =
        digits.length >= 10 ? digits.substring(digits.length - 10) : digits;

    if (!isAuthorized) {
      if (cleanPhone.length >= 4) {
        return '+91 ••••• ••${cleanPhone.substring(cleanPhone.length - 3)}';
      }
      return 'Authorized Doctors Only';
    }

    return cleanPhone.length == 10
        ? '+91 $cleanPhone'
        : (raw.startsWith('+') ? raw : '+91 $raw');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'patientId': patientId,
        'patient_id': patientId,
        'patientName': patientName,
        'patientPhone': patientPhone,
        'patientLanguages': patientLanguages,
        'problemCategory': problemCategory,
        'problemDescription': problemDescription,
        'symptoms': symptoms,
        'preferredLocation': preferredLocation,
        'state': state,
        'district': district,
        'districtId': districtId,
        'district_id': districtId,
        'city': city,
        'pincode': pincode,
        'latitude': latitude,
        'longitude': longitude,
        'attachments': attachments,
        'severity': severity,
        'submittedAt': submittedAt.toIso8601String(),
        'status': status,
        'assignedDoctorId': assignedDoctorId,
        'assignedDoctorName': assignedDoctorName,
        'assignedDoctorSpecialty': assignedDoctorSpecialty,
        'assignedDoctorClinic': assignedDoctorClinic,
        if (clinicId != null && clinicId!.isNotEmpty) 'clinicId': clinicId,
        'clinicPhone': clinicPhone,
        'assignedDoctorPhone': assignedDoctorPhone,
        'assignedDoctorFee': assignedDoctorFee,
        'preferredDoctorId': preferredDoctorId,
        'preferredDoctorName': preferredDoctorName,
        'preferredDoctorClinic': preferredDoctorClinic,
        'confirmedTimeSlot': confirmedTimeSlot,
        'confirmedDate': confirmedDate,
        'adminNotes': adminNotes,
        'whatsappNotificationSent': whatsappNotificationSent,
        'consultationMode': consultationMode,
        'scheduledEndTime': scheduledEndTime,
        'bufferEndTime': bufferEndTime,
        'durationMinutes': durationMinutes,
        'bufferMinutes': bufferMinutes,
        'actualStartAt': actualStartAt,
        'actualEndAt': actualEndAt,
        'delayMinutes': delayMinutes,
        'estimatedStartTime': estimatedStartTime,
        'rescheduleRequestStatus': rescheduleRequestStatus,
        'rescheduleRequestedDate': rescheduleRequestedDate,
        'rescheduleRequestedSlot': rescheduleRequestedSlot,
        'rescheduleRequestReason': rescheduleRequestReason,
        'patientDelayChoice': patientDelayChoice,
      };

  factory PatientConsultationRequest.fromJson(Map<String, dynamic> json) {
    final patientObj = json['patient'] is Map ? json['patient'] : {};
    String pickPatientName() {
      for (final raw in [
        patientObj['name'],
        json['patientName'],
        json['patient_name'],
      ]) {
        final s = (raw ?? '').toString().trim();
        final lower = s.toLowerCase();
        if (s.isNotEmpty &&
            lower != 'patient' &&
            lower != 'patient consultation' &&
            lower != 'null' &&
            !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
          return s;
        }
      }
      return (json['patientName'] ??
              json['patient_name'] ??
              patientObj['name'] ??
              '')
          .toString()
          .trim();
    }

    final desc =
        (json['problemDescription'] ?? json['problem_description'] ?? '')
            .toString();

    String? prefDocName =
        (json['preferredDoctorName'] ?? json['preferred_doctor_name'])
            ?.toString();
    String? prefDocClinic =
        (json['preferredDoctorClinic'] ?? json['preferred_doctor_clinic'])
            ?.toString();
    if (prefDocName == null &&
        desc.contains('Patient referred/recommended to ')) {
      try {
        final start = desc.indexOf('Patient referred/recommended to ') +
            'Patient referred/recommended to '.length;
        final end = desc.indexOf('(', start);
        if (end > start) {
          prefDocName = desc.substring(start, end).trim();
        }
        final clinicStart = desc.indexOf('(', start) + 1;
        final clinicEnd = desc.indexOf(')', clinicStart);
        if (clinicEnd > clinicStart) {
          prefDocClinic = desc.substring(clinicStart, clinicEnd).trim();
        }
      } catch (_) {}
    }

    final rawAssignedName = json['assignedDoctorName'] ??
        json['suggested_dentist']?['users']?['name'];
    final assignedNameClean = (rawAssignedName != null &&
            rawAssignedName.toString() != 'null' &&
            rawAssignedName.toString().trim().isNotEmpty)
        ? rawAssignedName.toString().trim()
        : null;

    final rawStatus = (json['status'] ?? 'PENDING_ADMIN_REVIEW').toString();

    return PatientConsultationRequest(
      id: (json['id'] ?? json['_id'] ?? '').toString(),
      patientId: (json['patientId'] ?? json['patient_id'] ?? patientObj['id'])
          ?.toString(),
      patientName: pickPatientName(),
      patientPhone: json['patientPhone'] ??
          json['patient_phone'] ??
          (patientObj['phone'] ?? ''),
      patientLanguages: PatientProfile.parseLanguages(
        json['patientLanguages'] ??
            json['patient_languages'] ??
            patientObj['languages'],
        preferredFallback: json['patientPreferredLanguage'] ??
            json['patient_preferred_language'] ??
            patientObj['preferredLanguage'] ??
            patientObj['preferred_language'],
      ),
      problemCategory:
          json['problemCategory'] ?? json['problem_category'] ?? '',
      problemDescription:
          json['problemDescription'] ?? json['problem_description'] ?? '',
      symptoms: json['symptoms'] ?? '',
      preferredLocation:
          json['preferredLocation'] ?? json['preferred_location'] ?? '',
      state:
          (json['state'] ?? json['patientState'] ?? patientObj['state'] ?? '')
              .toString(),
      district: (json['district'] ??
              json['patientDistrict'] ??
              patientObj['district'] ??
              '')
          .toString(),
      districtId: PatientProfile.cleanString(
        json['districtId'] ??
            json['district_id'] ??
            json['patientDistrictId'] ??
            patientObj['districtId'] ??
            patientObj['district_id'],
      ).isNotEmpty
          ? PatientProfile.cleanString(
              json['districtId'] ??
                  json['district_id'] ??
                  json['patientDistrictId'] ??
                  patientObj['districtId'] ??
                  patientObj['district_id'],
            )
          : null,
      city: (json['city'] ?? json['patientCity'] ?? patientObj['city'] ?? '')
          .toString(),
      pincode: (json['pincode'] ??
              json['patientPincode'] ??
              patientObj['pincode'] ??
              '')
          .toString(),
      latitude: (json['latitude'] ?? patientObj['latitude']) != null
          ? double.tryParse(
              (json['latitude'] ?? patientObj['latitude']).toString())
          : null,
      longitude: (json['longitude'] ?? patientObj['longitude']) != null
          ? double.tryParse(
              (json['longitude'] ?? patientObj['longitude']).toString())
          : null,
      attachments: List<String>.from(json['attachments'] ?? []),
      severity: json['severity'] ?? 'Moderate',
      submittedAt: json['submittedAt'] != null
          ? DateTime.parse(json['submittedAt'])
          : (json['created_at'] != null
              ? DateTime.parse(json['created_at'])
              : DateTime.now()),
      status: rawStatus,
      assignedDoctorId:
          (json['assignedDoctorId'] ?? json['suggested_dentist_id'])
              ?.toString(),
      assignedDoctorName: assignedNameClean,
      assignedDoctorSpecialty: json['assignedDoctorSpecialty'] ??
          json['suggested_dentist']?['speciality'],
      assignedDoctorClinic: json['assignedDoctorClinic'] ??
          json['suggested_dentist']?['clinics']?['clinic_name'],
      clinicId: (json['clinicId'] ??
              json['clinic_id'] ??
              (json['clinic'] is Map ? json['clinic']['id'] : null))
          ?.toString()
          .trim(),
      clinicPhone: (json['clinicPhoneFormatted'] ??
              json['clinicPhone'] ??
              json['clinic_phone'] ??
              json['clinic_contact_number'] ??
              (json['clinic'] is Map ? json['clinic']['phone'] : null))
          ?.toString()
          .trim(),
      assignedDoctorPhone: json['assignedDoctorPhone'] ??
          json['suggested_dentist']?['users']?['phone'],
      assignedDoctorFee: json['assignedDoctorFee'],
      preferredDoctorId:
          (json['preferredDoctorId'] ?? json['preferred_doctor_id'])
              ?.toString(),
      preferredDoctorName: prefDocName,
      preferredDoctorClinic: prefDocClinic,
      confirmedTimeSlot: json['confirmedTimeSlot'],
      confirmedDate: json['confirmedDate'],
      adminNotes: json['adminNotes'] ?? json['admin_notes'],
      whatsappNotificationSent: json['whatsappNotificationSent'] ?? false,
      consultationMode:
          (json['consultationMode'] ?? json['consultation_type'])?.toString(),
      scheduledEndTime:
          (json['scheduledEndTime'] ?? json['scheduled_end_time'])?.toString(),
      bufferEndTime:
          (json['bufferEndTime'] ?? json['buffer_end_time'])?.toString(),
      durationMinutes: int.tryParse(
          (json['durationMinutes'] ?? json['duration_minutes'] ?? '')
              .toString()),
      bufferMinutes: int.tryParse(
          (json['bufferMinutes'] ?? json['buffer_minutes'] ?? '').toString()),
      actualStartAt:
          (json['actualStartAt'] ?? json['actual_start_at'])?.toString(),
      actualEndAt: (json['actualEndAt'] ?? json['actual_end_at'])?.toString(),
      delayMinutes: int.tryParse(
              (json['delayMinutes'] ?? json['delay_minutes'] ?? '0')
                  .toString()) ??
          0,
      estimatedStartTime:
          (json['estimatedStartTime'] ?? json['estimated_start_time'])
              ?.toString(),
      rescheduleRequestStatus: (json['rescheduleRequestStatus'] ??
              (json['reschedule_request'] is Map
                  ? json['reschedule_request']['status']
                  : null))
          ?.toString(),
      rescheduleRequestedDate: (json['rescheduleRequestedDate'] ??
              (json['reschedule_request'] is Map
                  ? json['reschedule_request']['requestedDate']
                  : null))
          ?.toString(),
      rescheduleRequestedSlot: (json['rescheduleRequestedSlot'] ??
              (json['reschedule_request'] is Map
                  ? json['reschedule_request']['requestedTimeSlot']
                  : null))
          ?.toString(),
      rescheduleRequestReason: (json['rescheduleRequestReason'] ??
              (json['reschedule_request'] is Map
                  ? json['reschedule_request']['reason']
                  : null))
          ?.toString(),
      patientDelayChoice:
          (json['patientDelayChoice'] ?? json['patient_delay_choice'])
              ?.toString(),
    );
  }
}

/// Central state service for logged in patient, consultation requests, and doctor directory
/// Model representing a Clinic registered in GS HEALTH platform
class ClinicModel {
  final String id;
  final String userId;
  final String clinicName;
  final String location;
  final String clinicAddress;
  final String city;
  final String district;
  final String districtId;
  final String state;
  final String pincode;
  final String country;
  final String placeId;
  final double? latitude;
  final double? longitude;
  final int associatedDoctorsCount;
  final String phone;
  final String email;
  final String coverImageUrl;
  final bool isFeatured;
  final String featuredPlan;
  final double rating;
  final int reviewsCount;
  final bool verified;
  final String
      verificationStatus; // 'VERIFIED', 'PENDING_VERIFICATION', 'REJECTED', 'SUSPENDED'
  final List<String> services;
  final List<String> departmentIds;
  final List<Map<String, dynamic>> pricing;

  ClinicModel({
    required this.id,
    this.userId = '',
    required this.clinicName,
    required this.location,
    this.clinicAddress = '',
    this.city = '',
    this.district = '',
    this.districtId = '',
    this.state = '',
    this.pincode = '',
    this.country = 'India',
    this.placeId = '',
    this.latitude,
    this.longitude,
    this.associatedDoctorsCount = 0,
    this.phone = '',
    this.email = '',
    this.coverImageUrl = '',
    this.isFeatured = false,
    this.featuredPlan = '',
    this.rating = 5.0,
    this.reviewsCount = 0,
    this.verified = true,
    this.verificationStatus = 'VERIFIED',
    List<String>? services,
    List<String>? departmentIds,
    List<Map<String, dynamic>>? pricing,
  })  : services = services ?? const [],
        departmentIds = departmentIds ?? const [],
        pricing = pricing ?? const [];

  String get displayAddress =>
      clinicAddress.trim().isNotEmpty ? clinicAddress.trim() : location.trim();

  String get mapsUrl =>
      ClinicDirectionsHelper.extractSavedMapsUrl(placeId: placeId) ?? '';

  bool get hasMapsLink => mapsUrl.isNotEmpty;

  String get cityAndDistrict {
    final parts = <String>[
      if (city.trim().isNotEmpty) city.trim(),
      if (district.trim().isNotEmpty &&
          district.trim().toLowerCase() != city.trim().toLowerCase())
        district.trim(),
    ];
    return parts.join(', ');
  }

  String get cityStatePincode {
    final parts = <String>[
      if (city.trim().isNotEmpty) city.trim(),
      if (district.trim().isNotEmpty &&
          district.trim().toLowerCase() != city.trim().toLowerCase())
        district.trim(),
      if (state.trim().isNotEmpty) state.trim(),
      if (pincode.trim().isNotEmpty) pincode.trim(),
    ];
    return parts.join(', ');
  }

  factory ClinicModel.fromJson(Map<String, dynamic> json) {
    List<String> servList = [];
    final rawServ =
        json['departments'] is List ? json['departments'] : json['services'];
    if (rawServ is List) {
      final seen = <String>{};
      for (final s in rawServ) {
        final clean = s.toString().trim();
        if (clean.isNotEmpty && seen.add(clean.toLowerCase())) {
          servList.add(clean);
        }
      }
      servList.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }
    List<String> deptIdList = [];
    final rawDeptIds = json['departmentIds'] is List
        ? json['departmentIds']
        : json['department_ids'];
    if (rawDeptIds is List) {
      deptIdList = rawDeptIds
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
    }
    List<Map<String, dynamic>> priceList = [];
    if (json['pricing'] is List) {
      priceList = (json['pricing'] as List)
          .map((p) => p is Map<String, dynamic> ? p : <String, dynamic>{})
          .toList();
    }
    final userObj = json['users'] is Map
        ? json['users'] as Map
        : (json['user'] is Map ? json['user'] as Map : const {});
    final addr = (json['clinicAddress'] ??
            json['clinic_address'] ??
            json['location'] ??
            json['address'] ??
            '')
        .toString()
        .trim();
    final rawLat = json['latitude'] ?? userObj['latitude'];
    final rawLng = json['longitude'] ?? userObj['longitude'];
    final double? parsedLat =
        rawLat != null ? double.tryParse(rawLat.toString()) : null;
    final double? parsedLng =
        rawLng != null ? double.tryParse(rawLng.toString()) : null;
    final rawDocCount =
        json['associatedDoctorsCount'] ?? json['totalDoctors'] ?? 0;
    final int docCount = rawDocCount is int
        ? rawDocCount
        : (int.tryParse(rawDocCount.toString()) ?? 0);

    return ClinicModel(
      id: (json['id'] ?? json['clinicId'] ?? json['_id'] ?? '').toString(),
      userId:
          (json['user_id'] ?? json['userId'] ?? userObj['id'] ?? '').toString(),
      clinicName:
          (json['clinic_name'] ?? json['clinicName'] ?? userObj['name'] ?? '')
              .toString(),
      location: (json['location'] ?? addr).toString(),
      clinicAddress: addr,
      city: (json['city'] ?? userObj['city'] ?? '').toString().trim(),
      district: (json['district'] ??
              json['district_name'] ??
              json['districtName'] ??
              userObj['district'] ??
              userObj['district_name'] ??
              '')
          .toString()
          .trim(),
      districtId: (json['districtId'] ??
              json['district_id'] ??
              userObj['districtId'] ??
              userObj['district_id'] ??
              '')
          .toString()
          .trim(),
      state: (json['state'] ?? userObj['state'] ?? '').toString().trim(),
      pincode: (json['pincode'] ?? userObj['pincode'] ?? '').toString().trim(),
      country: ((json['country'] ?? userObj['country'] ?? 'India')
              .toString()
              .trim()
              .isNotEmpty
          ? (json['country'] ?? userObj['country'] ?? 'India').toString().trim()
          : 'India'),
      placeId: (json['placeId'] ??
              json['place_id'] ??
              userObj['placeId'] ??
              userObj['place_id'] ??
              '')
          .toString()
          .trim(),
      latitude: parsedLat,
      longitude: parsedLng,
      associatedDoctorsCount: docCount,
      phone: (json['phone'] ?? json['contact'] ?? userObj['phone'] ?? '')
          .toString(),
      email: (json['email'] ?? userObj['email'] ?? '').toString(),
      coverImageUrl:
          (json['cover_image_url'] ?? json['coverImageUrl'] ?? '').toString(),
      isFeatured: json['is_featured'] == true || json['isFeatured'] == true,
      featuredPlan:
          (json['featured_plan'] ?? json['featuredPlan'] ?? '').toString(),
      rating: double.tryParse((json['rating'] ?? 0).toString()) ?? 0.0,
      reviewsCount: int.tryParse(
              (json['reviews_count'] ?? json['reviewsCount'] ?? 0)
                  .toString()) ??
          0,
      verified: json['verified'] ?? true,
      verificationStatus: (json['verification_status'] ??
              json['verificationStatus'] ??
              'VERIFIED')
          .toString(),
      services: servList,
      departmentIds: deptIdList,
      pricing: priceList,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'clinicName': clinicName,
        'location': location,
        'clinicAddress': clinicAddress,
        'city': city,
        'district': district,
        'state': state,
        'pincode': pincode,
        'country': country,
        if (placeId.isNotEmpty) 'placeId': placeId,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        'associatedDoctorsCount': associatedDoctorsCount,
        'phone': phone,
        'email': email,
        'coverImageUrl': coverImageUrl,
        'isFeatured': isFeatured,
        'featuredPlan': featuredPlan,
        'rating': rating,
        'reviewsCount': reviewsCount,
        'verified': verified,
        'verificationStatus': verificationStatus,
        'services': services,
        'departments': services,
        'departmentIds': departmentIds,
        'pricing': pricing,
      };
}

/// Model representing an In-App Notification for Patient, Dentist, or Admin
class AppNotificationModel {
  final String id;
  final String recipientRole; // 'Patient', 'Dentist', 'Admin'
  final String recipientId;
  final String title;
  final String message;
  final DateTime timestamp;
  bool isRead;
  final String type;
  final String referralId;

  AppNotificationModel({
    required this.id,
    required this.recipientRole,
    required this.recipientId,
    required this.title,
    required this.message,
    required this.timestamp,
    this.isRead = false,
    this.type = '',
    this.referralId = '',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'recipientRole': recipientRole,
        'recipientId': recipientId,
        'title': title,
        'message': message,
        'timestamp': timestamp.toIso8601String(),
        'isRead': isRead,
        'type': type,
        'referralId': referralId,
      };

  factory AppNotificationModel.fromJson(Map<String, dynamic> json) =>
      AppNotificationModel(
        id: json['id'] ?? '',
        recipientRole: json['recipientRole'] ?? 'Patient',
        recipientId: json['recipientId'] ?? '',
        title: json['title'] ?? '',
        message: json['message'] ?? '',
        timestamp: json['timestamp'] != null
            ? DateTime.parse(json['timestamp'])
            : DateTime.now(),
        isRead: json['isRead'] ?? false,
        type: (json['type'] ?? '').toString(),
        referralId: (json['referralId'] ?? json['referral_id'] ?? '').toString(),
      );
}

class PatientProblemService extends ChangeNotifier {
  final ApiService _api;

  // Optional injection for testing; defaults to the shared production instance.
  static final PatientProblemService _instance =
      PatientProblemService._internal();
  factory PatientProblemService({ApiService? api}) =>
      api == null ? _instance : PatientProblemService._internal(api);

  late final Future<void> _storageLoadFuture;
  Future<void> ensureStorageLoaded() => _storageLoadFuture;

  PatientProblemService._internal([ApiService? api])
      : _api = api ?? ApiService() {
    _storageLoadFuture = _loadFromStorage();
  }

  // Admin Mode state flag
  bool _isAdminMode = false;
  bool get isAdminMode => _isAdminMode;

  void setAdminMode(bool enabled) {
    final changed = _isAdminMode != enabled;
    _isAdminMode = enabled;
    if (changed && enabled) {
      syncProblemRequestsFromApi();
    }
  }

  // Current Logged-in Patient Profile
  PatientProfile currentPatient = PatientProfile();

  // In-memory cache for user profile photos across sessions
  final Map<String, Uint8List> _userPhotoCache = {};

  // Current Logged-in Doctor Profile
  DoctorModel? currentDoctor;

  // Directory of All Doctors in the Platform
  final List<DoctorModel> _allDoctors = [];
  final Set<String> _syncedAppointmentIds = <String>{};
  final Set<String> _syncedProblemRequestIds = <String>{};

  // Monotonic sync sequence guards & doctor activity sync status (prevents stale responses & preserves cache on network failure)
  int _appointmentsSyncSeq = 0;
  int _dentistAssignedSyncSeq = 0;
  int _problemReqsSyncSeq = 0;

  // Monotonic epoch & single-flight state machine for Patient registration verification
  int _patientProfileSyncEpoch = 0;
  PatientRegistrationStatus _patientRegistrationStatus =
      PatientRegistrationStatus.loading;
  String _patientRegistrationUserId = '';
  String? _patientRegistrationError;
  Future<PatientRegistrationStatus>? _patientProfileVerifyInFlight;
  String _patientProfileVerifyInFlightUserId = '';

  PatientRegistrationStatus get patientRegistrationStatus =>
      _patientRegistrationStatus;
  String get patientRegistrationUserId => _patientRegistrationUserId;
  String? get patientRegistrationError => _patientRegistrationError;
  bool get isVerifyingPatientRegistration =>
      _patientProfileVerifyInFlight != null;

  /// Initializes or updates the authoritative patient registration state for
  /// [userId] and bumps the monotonic sync epoch so any older in-flight profile
  /// requests from a previous session or pre-registration state are ignored.
  void beginPatientRegistrationSession({
    required String userId,
    required PatientRegistrationStatus initialStatus,
    String? errorMessage,
  }) {
    final cleanUid = userId.trim();
    _patientProfileSyncEpoch++;
    if (_patientProfileVerifyInFlightUserId != cleanUid) {
      _patientProfileVerifyInFlight = null;
      _patientProfileVerifyInFlightUserId = '';
    }
    _patientRegistrationUserId = cleanUid;
    _patientRegistrationStatus = initialStatus;
    _patientRegistrationError = errorMessage;
    notifyListeners();
  }

  /// True when [patient] looks like an auto-created OTP stub account rather
  /// than a real registered patient profile.
  bool _looksLikePatientStubProfile(
    PatientProfile patient, {
    UserSession? session,
  }) {
    final name = (patient.name.trim().isNotEmpty
            ? patient.name.trim()
            : (session?.name?.trim() ?? ''))
        .toLowerCase();
    final email = (patient.email.trim().isNotEmpty
            ? patient.email.trim()
            : (session?.email?.trim() ?? ''))
        .toLowerCase();

    final hasGenericName =
        name.isEmpty || name == 'patient' || name.startsWith('user_');
    final hasSyntheticOrEmptyEmail = email.isEmpty ||
        email.endsWith('@dentaguru.internal') ||
        email == 'patient@dentaguru.com' ||
        (email.startsWith('user_') && email.contains('@dentaguru.'));
    final hasCoreProfileDetails = patient.city.trim().isNotEmpty ||
        patient.pincode.trim().isNotEmpty ||
        patient.address.trim().isNotEmpty ||
        patient.age.trim().isNotEmpty ||
        patient.hasValidGender;

    return hasGenericName && hasSyntheticOrEmptyEmail && !hasCoreProfileDetails;
  }

  /// Strictly patient-scoped operational history check (appointments/requests,
  /// medical records, sent/received referrals — NEVER favourites and NEVER
  /// records belonging to a different patient account).
  bool hasOwnOperationalPatientHistory({String? patientId}) {
    final cleanId = (patientId ??
            SessionService().currentSession?.userId ??
            currentPatient.id)
        .trim();

    final hasOwnRequests = cleanId.isNotEmpty
        ? _requests.any((r) => (r.patientId ?? '').trim() == cleanId)
        : _requests.isNotEmpty;
    if (hasOwnRequests) return true;

    final hasOwnMedicalRecords = cleanId.isNotEmpty
        ? _medicalRecords.any((m) {
            final pid = (m['patientId'] ?? m['patient_id'] ?? '')
                .toString()
                .trim();
            return pid == cleanId;
          })
        : _medicalRecords.isNotEmpty;
    if (hasOwnMedicalRecords) return true;

    final hasOwnSentReferrals = cleanId.isNotEmpty
        ? _myCreatedPatientReferrals
            .any((r) => r.referrerPatientId.trim() == cleanId)
        : _myCreatedPatientReferrals.isNotEmpty;
    if (hasOwnSentReferrals) return true;

    final hasOwnReceivedReferrals = cleanId.isNotEmpty
        ? _receivedForMePatientReferrals
            .any((r) => (r.referredPatientId ?? '').trim() == cleanId)
        : _receivedForMePatientReferrals.isNotEmpty;
    return hasOwnReceivedReferrals;
  }

  /// Evaluates deterministic registration status from local session + profile
  /// + strictly scoped operational history without guessing `registered` when
  /// explicitly pending or stubbed.
  PatientRegistrationStatus evaluateLocalPatientRegistrationStatus({
    UserSession? sessionOverride,
  }) {
    final sess = sessionOverride ?? SessionService().currentSession;
    final meta = sess?.metadata ?? const <String, dynamic>{};
    final activeUid = (sess?.canonicalUserId.trim().isNotEmpty == true
        ? sess!.canonicalUserId.trim()
        : (sess?.userId.trim().isNotEmpty == true
            ? sess!.userId.trim()
            : currentPatient.id.trim()));

    final explicitlyCompleted = meta['profileCompleted'] == true;
    final explicitlyNewOrPending =
        meta['isNewPatient'] == true || meta['requiresProfileCompletion'] == true;

    if (explicitlyCompleted) return PatientRegistrationStatus.registered;

    if (hasOwnOperationalPatientHistory(patientId: activeUid)) {
      return PatientRegistrationStatus.registered;
    }

    if (explicitlyNewOrPending) {
      return PatientRegistrationStatus.incomplete;
    }

    if (currentPatient.isProfileComplete) {
      return PatientRegistrationStatus.registered;
    }

    final isStub =
        _looksLikePatientStubProfile(currentPatient, session: sess);
    if (!isStub || _myDoctorIds.isNotEmpty || _myClinicIds.isNotEmpty) {
      return PatientRegistrationStatus.registered;
    }

    return PatientRegistrationStatus.incomplete;
  }
  bool _hasSyncedDoctorActivity = false;
  bool _isSyncingDoctorActivity = false;
  String? _doctorActivitySyncError;
  bool _isSyncingMyReferrals = false;
  bool get isSyncingMyReferrals => _isSyncingMyReferrals;
  bool _hasSyncedMyReferrals = false;
  bool get hasSyncedMyReferrals => _hasSyncedMyReferrals;
  String? _myReferralsSyncError;
  String? get myReferralsSyncError => _myReferralsSyncError;

  bool get hasSyncedDoctorActivity => _hasSyncedDoctorActivity;
  bool get isSyncingDoctorActivity => _isSyncingDoctorActivity;
  String? get doctorActivitySyncError => _doctorActivitySyncError;

  bool _isAppointmentRecord(PatientConsultationRequest r) {
    final cleanId = r.id.trim();
    if (cleanId.isNotEmpty && _syncedAppointmentIds.contains(cleanId)) {
      return true;
    }
    if (cleanId.startsWith('APT-')) return true;
    if (r.problemDescription.startsWith('Scheduled ')) return true;
    if (r.confirmedDate != null &&
        r.confirmedDate!.trim().isNotEmpty &&
        r.confirmedTimeSlot != null &&
        r.confirmedTimeSlot!.trim().isNotEmpty) {
      return true;
    }
    return false;
  }

  List<DoctorModel> get allDoctors => List.unmodifiable(_allDoctors);

  /// Patient-facing available doctors only (excludes doctors whose availability is OFF or suspended).
  List<DoctorModel> get availableDoctors =>
      List.unmodifiable(_allDoctors.where((d) => d.isAvailable));

  /// Returns true when [doc] has availability enabled and is not completely blocked/zero-slot
  /// across the upcoming 7-day booking window in cache.
  bool isDoctorCurrentlyBookable(DoctorModel doc) {
    if (!doc.isAvailable) return false;
    final now = DateTime.now();
    int cachedDays = 0;
    int openDays = 0;
    for (int offset = 1; offset <= 7; offset++) {
      final d =
          DateTime(now.year, now.month, now.day).add(Duration(days: offset));
      final dStr =
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      DoctorAvailabilityModel? avail = _availabilityCache['${doc.id}_$dStr'];
      if (avail == null) {
        final prefix = '${doc.id}_${dStr}_';
        for (final entry in _availabilityCache.entries) {
          if (entry.key.startsWith(prefix)) {
            avail = entry.value;
            break;
          }
        }
      }
      if (avail == null && doc.userId.isNotEmpty) {
        avail = _availabilityCache['${doc.userId}_$dStr'];
      }
      if (avail != null) {
        cachedDays++;
        if (!avail.isBlocked &&
            avail.isWorkingDay &&
            avail.availableSlots.isNotEmpty) {
          openDays++;
        }
      }
    }
    if (cachedDays >= 7 && openDays == 0) {
      return false;
    }
    return true;
  }

  /// Resolves deduplicated, bookable doctors matching [specialtyName], falling back to
  /// available General Medicine doctors when the selected specialty has zero bookable doctors.
  ({
    List<DoctorModel> doctors,
    bool usedGeneralMedicineFallback,
    String resolvedSpecialty,
  }) getAvailableDoctorsForSpecialtyWithFallback(
    String specialtyName, {
    String searchQuery = '',
  }) {
    final resolvedSpecialty =
        SpecialtyClinicalConfig.forSpecialty(specialtyName).name;

    // 1. Deduplicate bookable doctors by canonical identity (userId > email > phone > name|specialty)
    final seenKeys = <String>{};
    final uniqueBookable = <DoctorModel>[];
    for (final d in _allDoctors) {
      if (!isDoctorCurrentlyBookable(d)) continue;
      final canonicalKey = d.userId.trim().isNotEmpty
          ? 'uid:${d.userId.trim().toLowerCase()}'
          : (d.email.trim().isNotEmpty
              ? 'email:${d.email.trim().toLowerCase()}'
              : (d.phone.trim().isNotEmpty
                  ? 'phone:${d.phone.trim()}'
                  : 'ns:${d.name.trim().toLowerCase()}|${d.specialty.trim().toLowerCase()}'));
      if (seenKeys.add(canonicalKey)) {
        uniqueBookable.add(d);
      }
    }

    bool matchesSpec(DoctorModel d, String targetSpec) {
      final targetNorm =
          SpecialtyClinicalConfig.forSpecialty(targetSpec).name.toLowerCase();
      final docNorm =
          SpecialtyClinicalConfig.forSpecialty(d.specialty).name.toLowerCase();
      if (docNorm == targetNorm) return true;
      return MedicalSpecialtyModel.matchesSpecialtyFilter(
        d.specialty,
        targetSpec,
        specialties: _specialties,
      );
    }

    final q = searchQuery.trim().toLowerCase();
    final qMatchesSelectedSpec = q.isEmpty ||
        resolvedSpecialty.toLowerCase().contains(q) ||
        SpecialtyClinicalConfig.forSpecialty(resolvedSpecialty)
            .aliases
            .any((a) => a.contains(q));

    final primaryMatches = uniqueBookable.where((d) {
      if (!matchesSpec(d, resolvedSpecialty)) return false;
      if (q.isEmpty || qMatchesSelectedSpec) return true;
      return d.name.toLowerCase().contains(q) ||
          d.specialty.toLowerCase().contains(q) ||
          d.clinicName.toLowerCase().contains(q);
    }).toList();

    if (primaryMatches.isNotEmpty) {
      return (
        doctors: primaryMatches,
        usedGeneralMedicineFallback: false,
        resolvedSpecialty: resolvedSpecialty,
      );
    }

    if (resolvedSpecialty.toLowerCase() != 'general medicine') {
      final gmFallback = uniqueBookable
          .where((d) => matchesSpec(d, 'General Medicine'))
          .toList();
      if (gmFallback.isNotEmpty) {
        return (
          doctors: gmFallback,
          usedGeneralMedicineFallback: true,
          resolvedSpecialty: resolvedSpecialty,
        );
      }
    }

    return (
      doctors: const <DoctorModel>[],
      usedGeneralMedicineFallback: false,
      resolvedSpecialty: resolvedSpecialty,
    );
  }

  void addTestDoctor(DoctorModel doc) {
    _allDoctors.add(doc);
    notifyListeners();
  }

  void addTestClinic(ClinicModel clinic) {
    _allClinics.add(clinic);
    notifyListeners();
  }

  void addTestRequest(PatientConsultationRequest req) {
    _requests.add(req);
    notifyListeners();
  }

  void addTestAssignedRequest(PatientConsultationRequest req) {
    _dentistAssignedRequests.add(req);
    if (!_requests.any((r) => r.id == req.id)) {
      _requests.add(req);
    }
    notifyListeners();
  }

  void addTestPatient(PatientProfile patient) {
    _allPatients.add(patient);
    notifyListeners();
  }

  @visibleForTesting
  void setDoctorsForTesting(List<DoctorModel> doctors,
      {List<DoctorModel> myDoctors = const []}) {
    _allDoctors
      ..clear()
      ..addAll(doctors);
    _myDoctorIds.clear();
    _myDoctorsMutationEpoch++;
    final activePId = _resolveActivePatientId();
    _myDoctorsOwnerPatientId = activePId.isNotEmpty ? activePId : '__testing__';
    for (final d in myDoctors) {
      if (d.id.trim().isNotEmpty) _myDoctorIds.add(d.id.trim());
      if (d.userId.trim().isNotEmpty) _myDoctorIds.add(d.userId.trim());
    }
    notifyListeners();
  }

  @visibleForTesting
  void setClinicsForTesting(List<ClinicModel> clinics,
      {List<ClinicModel> myFavouriteClinics = const []}) {
    _allClinics
      ..clear()
      ..addAll(clinics);
    _myClinicIds.clear();
    _myClinicsMutationEpoch++;
    final activePId = _resolveActivePatientId();
    _myClinicsOwnerPatientId = activePId.isNotEmpty ? activePId : '__testing__';
    for (final c in myFavouriteClinics) {
      if (c.id.trim().isNotEmpty) _myClinicIds.add(c.id.trim());
      if (c.userId.trim().isNotEmpty) _myClinicIds.add(c.userId.trim());
    }
    notifyListeners();
  }

  @visibleForTesting
  void addTestSubAdminForTesting(Map<String, dynamic> subAdmin) {
    _subAdmins.add(Map<String, dynamic>.from(subAdmin));
    notifyListeners();
  }

  void setTestDistricts(List<Map<String, dynamic>> list) {
    _districts.clear();
    _districts.addAll(list);
    notifyListeners();
  }

  void setTestAssignmentHistory(List<Map<String, dynamic>> list) {
    _assignmentHistory.clear();
    _assignmentHistory.addAll(list);
    notifyListeners();
  }

  @visibleForTesting
  void setDistrictReportsForTesting(List<Map<String, dynamic>> list) {
    _districtReports
      ..clear()
      ..addAll(list.map((e) => Map<String, dynamic>.from(e)));
    notifyListeners();
  }

  @visibleForTesting
  void setSpecialtiesForTesting(List<MedicalSpecialtyModel> specs) {
    _specialtyAnalyticsReport.clear();
    _specialties
      ..clear()
      ..addAll(specs);
    notifyListeners();
  }

  PatientProfile? _pendingReferralPatient;
  PatientProfile? get pendingReferralPatient => _pendingReferralPatient;

  void setPendingReferralPatient(PatientProfile? p) {
    _pendingReferralPatient = p;
    notifyListeners();
  }

  void clearPendingReferralPatient() {
    _pendingReferralPatient = null;
    notifyListeners();
  }

  // Helper to safely access auth user ID without throwing when uninitialized
  String? get _safeAuthUserId {
    return SupabaseService.safeCurrentUser?.id;
  }

  // Helper to safely access auth user email without throwing when uninitialized
  String? get _safeAuthUserEmail {
    return SupabaseService.safeCurrentUser?.email?.trim().toLowerCase();
  }

  // Scoped "My Favourite Doctors" saved strictly for the currently logged-in patient
  final Set<String> _myDoctorIds = {};
  final List<DoctorModel> _myDoctorProfiles = [];
  String _myDoctorsOwnerPatientId = '';
  int _myDoctorsMutationEpoch = 0;

  String _resolveActivePatientId() {
    final profileId = currentPatient.id.trim();
    if (profileId.isNotEmpty) return profileId;
    final sessId =
        (SessionService().currentSession?.canonicalUserId ?? '').trim();
    if (sessId.isNotEmpty) return sessId;
    return (_safeAuthUserId ?? '').trim();
  }

  bool _isMyDoctorsCacheValidForActivePatient() {
    if (_myDoctorsOwnerPatientId == '__testing__') return true;
    final activePId = _resolveActivePatientId();
    if (activePId.isEmpty) return false;
    return _myDoctorsOwnerPatientId == activePId;
  }

  Set<String> get myDoctorIds {
    if (!_isMyDoctorsCacheValidForActivePatient()) return const {};
    return Set.unmodifiable(_myDoctorIds);
  }

  List<DoctorModel> get myDoctors {
    if (!_isMyDoctorsCacheValidForActivePatient() || _myDoctorIds.isEmpty) {
      return [];
    }
    bool matchesId(DoctorModel d) =>
        (d.id.isNotEmpty && _myDoctorIds.contains(d.id)) ||
        (d.userId.isNotEmpty && _myDoctorIds.contains(d.userId)) ||
        (d.email.isNotEmpty && _myDoctorIds.contains(d.email.toLowerCase()));

    final result = <DoctorModel>[];
    final seenKeys = <String>{};
    for (final d in [..._allDoctors, ..._myDoctorProfiles]) {
      if (d.isAccountDeleted || !matchesId(d)) continue;
      final key = d.id.trim().isNotEmpty ? d.id.trim() : d.userId.trim();
      if (key.isNotEmpty && !seenKeys.add(key)) continue;
      result.add(d);
    }
    return result;
  }

  bool isDoctorAdded(String doctorId) {
    if (!_isMyDoctorsCacheValidForActivePatient()) return false;
    if (doctorId.trim().isEmpty) return false;
    final cleanId = doctorId.trim();
    if (_myDoctorIds.contains(cleanId)) return true;

    final doc = _allDoctors.firstWhere(
      (d) =>
          d.id == cleanId ||
          d.userId == cleanId ||
          (d.email.isNotEmpty &&
              d.email.toLowerCase() == cleanId.toLowerCase()),
      orElse: () => DoctorModel(
        id: '',
        name: '',
        specialty: '',
        qualification: '',
        experienceYears: 0,
        rating: 0,
        reviewCount: 0,
        clinicName: '',
        phone: '',
        email: '',
        status: '',
        nextAvailableSlots: [],
        consultationFee: '',
      ),
    );

    if (doc.id.isNotEmpty && _myDoctorIds.contains(doc.id)) return true;
    if (doc.userId.isNotEmpty && _myDoctorIds.contains(doc.userId)) return true;
    if (doc.email.isNotEmpty && _myDoctorIds.contains(doc.email.toLowerCase())) {
      return true;
    }
    return false;
  }

  Future<void> addDoctorToMyDoctors(DoctorModel doctor) async {
    final pId = _resolveActivePatientId();
    final targetDocId = doctor.id.trim().isNotEmpty
        ? doctor.id.trim()
        : (doctor.userId.trim().isNotEmpty
            ? doctor.userId.trim()
            : doctor.email.trim().toLowerCase());
    if (pId.isEmpty || targetDocId.isEmpty) return;

    if (_myDoctorsOwnerPatientId != pId) {
      _myDoctorIds.clear();
      _myDoctorsOwnerPatientId = pId;
    }

    _myDoctorsMutationEpoch++;
    _myDoctorIds.add(targetDocId);
    if (doctor.id.trim().isNotEmpty) _myDoctorIds.add(doctor.id.trim());
    if (doctor.userId.trim().isNotEmpty) _myDoctorIds.add(doctor.userId.trim());

    await _saveToStorage();
    notifyListeners();

    await ApiService()
        .addDoctorToMyDoctors(patientId: pId, doctorId: targetDocId);
  }

  Future<void> removeDoctorFromMyDoctors(DoctorModel doctor) async {
    final pId = _resolveActivePatientId();
    if (pId.isEmpty) return;
    final targetDocId = doctor.id.trim().isNotEmpty
        ? doctor.id.trim()
        : (doctor.userId.trim().isNotEmpty
            ? doctor.userId.trim()
            : doctor.email.trim().toLowerCase());
    if (targetDocId.isEmpty) return;

    if (_myDoctorsOwnerPatientId != pId) {
      _myDoctorIds.clear();
      _myDoctorsOwnerPatientId = pId;
    }

    _myDoctorsMutationEpoch++;
    _myDoctorIds.remove(targetDocId);
    if (doctor.id.trim().isNotEmpty) _myDoctorIds.remove(doctor.id.trim());
    if (doctor.userId.trim().isNotEmpty) {
      _myDoctorIds.remove(doctor.userId.trim());
    }
    if (doctor.email.trim().isNotEmpty) {
      _myDoctorIds.remove(doctor.email.trim().toLowerCase());
    }

    await _saveToStorage();
    notifyListeners();

    await ApiService()
        .removeDoctorFromMyDoctors(patientId: pId, doctorId: targetDocId);
    // Clean up alternate doctor userId if stored under userId earlier (scoped strictly to pId)
    if (doctor.userId.trim().isNotEmpty &&
        doctor.userId.trim() != targetDocId) {
      await ApiService().removeDoctorFromMyDoctors(
          patientId: pId, doctorId: doctor.userId.trim());
    }
  }

  Future<void> syncMyDoctorsFromApi() async {
    final requestPatientId = _resolveActivePatientId();
    if (requestPatientId.isEmpty) {
      if (_myDoctorsOwnerPatientId != '__testing__' &&
          (_myDoctorIds.isNotEmpty || _myDoctorsOwnerPatientId.isNotEmpty)) {
        _myDoctorIds.clear();
        _myDoctorProfiles.clear();
        _myDoctorsOwnerPatientId = '';
        _myDoctorsMutationEpoch++;
        notifyListeners();
      }
      return;
    }

    // If active patient switched, immediately clear stale in-memory IDs and hydrate ONLY this patient's local cache
    if (_myDoctorsOwnerPatientId != requestPatientId) {
      _myDoctorIds.clear();
      _myDoctorProfiles.clear();
      _myDoctorsOwnerPatientId = requestPatientId;
      _myDoctorsMutationEpoch++;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('dentaguru_my_doctor_ids');
        final scopedJson =
            prefs.getString('dentaguru_my_doctor_ids_$requestPatientId');
        if (scopedJson != null &&
            scopedJson.isNotEmpty &&
            _resolveActivePatientId() == requestPatientId) {
          final List list = jsonDecode(scopedJson);
          _myDoctorIds.addAll(
              list.map((e) => e.toString().trim()).where((e) => e.isNotEmpty));
        }
      } catch (_) {}
      notifyListeners();
    }

    final startEpoch = _myDoctorsMutationEpoch;
    try {
      final payload = await ApiService()
          .fetchMyDoctorsWithProfilesAuthoritative(patientId: requestPatientId);
      // Guard against stale async completion after logout, account switch, or newer add/remove mutation
      if (_resolveActivePatientId() != requestPatientId ||
          _myDoctorsMutationEpoch != startEpoch) {
        return;
      }

      final docIds = payload['doctorIds'];
      final rawDocs = payload['doctors'];
      if (docIds is List) {
        _myDoctorIds
          ..clear()
          ..addAll(docIds
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty));
        _myDoctorProfiles.clear();
        if (rawDocs is List) {
          for (final item in rawDocs) {
            if (item is Map) {
              _myDoctorProfiles
                  .add(DoctorModel.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
        _myDoctorsOwnerPatientId = requestPatientId;
        await _saveToStorage();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync my doctors error: $e');
    }
  }

  // Directory of All Clinics in the Platform
  final List<ClinicModel> _allClinics = [];

  List<ClinicModel> get allClinics => List.unmodifiable(_allClinics);

  // Scoped "My Favourite Clinics" saved strictly for the currently logged-in patient
  final Set<String> _myClinicIds = {};
  String _myClinicsOwnerPatientId = '';
  int _myClinicsMutationEpoch = 0;

  bool _isMyClinicsCacheValidForActivePatient() {
    if (_myClinicsOwnerPatientId == '__testing__') return true;
    final activePId = _resolveActivePatientId();
    if (activePId.isEmpty) return false;
    return _myClinicsOwnerPatientId == activePId;
  }

  Set<String> get myFavouriteClinicIds {
    if (!_isMyClinicsCacheValidForActivePatient()) return const {};
    return Set.unmodifiable(_myClinicIds);
  }

  List<ClinicModel> get myFavouriteClinics {
    if (!_isMyClinicsCacheValidForActivePatient() || _myClinicIds.isEmpty) {
      return [];
    }
    return _allClinics.where((c) {
      return (c.id.isNotEmpty && _myClinicIds.contains(c.id)) ||
          (c.userId.isNotEmpty && _myClinicIds.contains(c.userId));
    }).toList();
  }

  /// Resolves clinic model matching a doctor's clinicId or clinicName (if registered in directory).
  ClinicModel? findClinicForDoctor(DoctorModel doctor) {
    final docClinicId = doctor.clinicId.trim();
    final docClinicName = doctor.clinicName.trim().toLowerCase();
    for (final c in _allClinics) {
      if (docClinicId.isNotEmpty &&
          (c.id.trim() == docClinicId || c.userId.trim() == docClinicId)) {
        return c;
      }
      if (docClinicName.isNotEmpty &&
          c.clinicName.trim().toLowerCase() == docClinicName) {
        return c;
      }
    }
    return null;
  }

  bool isClinicFavourite(String clinicId) {
    if (!_isMyClinicsCacheValidForActivePatient()) return false;
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) return false;
    if (_myClinicIds.contains(cleanId)) return true;

    for (final c in _allClinics) {
      if (c.id.trim() == cleanId || c.userId.trim() == cleanId) {
        if (c.id.trim().isNotEmpty && _myClinicIds.contains(c.id.trim())) {
          return true;
        }
        if (c.userId.trim().isNotEmpty &&
            _myClinicIds.contains(c.userId.trim())) {
          return true;
        }
      }
    }
    return false;
  }

  Future<bool> addClinicToMyFavourites(ClinicModel clinic) async {
    final pId = _resolveActivePatientId();
    final targetClinicId =
        clinic.id.trim().isNotEmpty ? clinic.id.trim() : clinic.userId.trim();
    if (pId.isEmpty || targetClinicId.isEmpty) return false;

    if (_myClinicsOwnerPatientId != pId) {
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = pId;
    }

    final previousIds = Set<String>.from(_myClinicIds);
    _myClinicsMutationEpoch++;
    _myClinicIds.add(targetClinicId);
    if (clinic.id.trim().isNotEmpty) _myClinicIds.add(clinic.id.trim());
    if (clinic.userId.trim().isNotEmpty) _myClinicIds.add(clinic.userId.trim());

    notifyListeners();

    final ok = await ApiService()
        .addClinicToMyFavourites(patientId: pId, clinicId: targetClinicId);
    if (!ok) {
      _myClinicIds
        ..clear()
        ..addAll(previousIds);
      _myClinicsMutationEpoch++;
      await _saveToStorage();
      notifyListeners();
      return false;
    }

    await _saveToStorage();
    return true;
  }

  Future<bool> removeClinicFromMyFavourites(ClinicModel clinic) async {
    final pId = _resolveActivePatientId();
    if (pId.isEmpty) return false;
    final targetClinicId =
        clinic.id.trim().isNotEmpty ? clinic.id.trim() : clinic.userId.trim();
    if (targetClinicId.isEmpty) return false;

    if (_myClinicsOwnerPatientId != pId) {
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = pId;
    }

    final previousIds = Set<String>.from(_myClinicIds);
    _myClinicsMutationEpoch++;
    _myClinicIds.remove(targetClinicId);
    if (clinic.id.trim().isNotEmpty) _myClinicIds.remove(clinic.id.trim());
    if (clinic.userId.trim().isNotEmpty) {
      _myClinicIds.remove(clinic.userId.trim());
    }

    notifyListeners();

    bool ok = await ApiService()
        .removeClinicFromMyFavourites(patientId: pId, clinicId: targetClinicId);
    if (clinic.userId.trim().isNotEmpty &&
        clinic.userId.trim() != targetClinicId) {
      final secondaryOk = await ApiService().removeClinicFromMyFavourites(
          patientId: pId, clinicId: clinic.userId.trim());
      ok = ok || secondaryOk;
    }

    if (!ok) {
      _myClinicIds
        ..clear()
        ..addAll(previousIds);
      _myClinicsMutationEpoch++;
      await _saveToStorage();
      notifyListeners();
      return false;
    }

    await _saveToStorage();
    return true;
  }

  Future<void> syncMyFavouriteClinicsFromApi() async {
    final requestPatientId = _resolveActivePatientId();
    if (requestPatientId.isEmpty) {
      if (_myClinicsOwnerPatientId != '__testing__' &&
          (_myClinicIds.isNotEmpty || _myClinicsOwnerPatientId.isNotEmpty)) {
        _myClinicIds.clear();
        _myClinicsOwnerPatientId = '';
        _myClinicsMutationEpoch++;
        notifyListeners();
      }
      return;
    }

    if (_myClinicsOwnerPatientId != requestPatientId) {
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = requestPatientId;
      _myClinicsMutationEpoch++;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('dentaguru_my_clinic_ids');
        final scopedJson =
            prefs.getString('dentaguru_my_clinic_ids_$requestPatientId');
        if (scopedJson != null &&
            scopedJson.isNotEmpty &&
            _resolveActivePatientId() == requestPatientId) {
          final List list = jsonDecode(scopedJson);
          _myClinicIds.addAll(
              list.map((e) => e.toString().trim()).where((e) => e.isNotEmpty));
        }
      } catch (_) {}
      notifyListeners();
    }

    final startEpoch = _myClinicsMutationEpoch;
    try {
      final clinicIds = await ApiService()
          .fetchMyFavouriteClinicsAuthoritative(patientId: requestPatientId);
      if (_resolveActivePatientId() != requestPatientId ||
          _myClinicsMutationEpoch != startEpoch) {
        return;
      }

      if (clinicIds != null) {
        _myClinicIds
          ..clear()
          ..addAll(clinicIds.map((e) => e.trim()).where((e) => e.isNotEmpty));
        _myClinicsOwnerPatientId = requestPatientId;
        await _saveToStorage();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync my favourite clinics error: $e');
    }
  }

  // List of Consultation Requests
  final List<PatientConsultationRequest> _requests = [];

  List<PatientConsultationRequest> get requests => List.unmodifiable(_requests);

  // List of Consultation Requests Assigned to Logged-In Dentist
  final List<PatientConsultationRequest> _dentistAssignedRequests = [];

  List<PatientConsultationRequest> get dentistAssignedRequests =>
      List.unmodifiable(_dentistAssignedRequests);

  Future<bool> deleteProblemRequest(String id) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return false;
    final isDraftOnly = cleanId.startsWith('PR-') || cleanId.startsWith('REQ-');
    if (!isDraftOnly) {
      try {
        final ok = await _api.deleteProblemRequest(cleanId);
        if (!ok) {
          return false;
        }
      } catch (e) {
        debugPrint('Error deleting problem request: $e');
        return false;
      }
    }
    _requests.removeWhere((r) => r.id == cleanId);
    _syncedProblemRequestIds.remove(cleanId);
    _saveToStorage();
    notifyListeners();
    return true;
  }

  // List of In-App Notifications
  final List<AppNotificationModel> _appNotifications = [];

  List<AppNotificationModel> get appNotifications =>
      List.unmodifiable(_appNotifications);

  static int _notificationSeq = 0;

  void addNotification({
    required String recipientRole,
    required String recipientId,
    required String title,
    required String message,
  }) {
    final cleanRole = recipientRole.trim();
    final cleanRecId = recipientId.trim();
    if (cleanRole.toLowerCase() == 'patient' &&
        (cleanRecId.isEmpty || cleanRecId.toUpperCase() == 'ALL')) {
      return;
    }
    final notif = AppNotificationModel(
      id: 'NOTIF-${DateTime.now().millisecondsSinceEpoch}-${++_notificationSeq}',
      recipientRole: cleanRole,
      recipientId: cleanRecId,
      title: title,
      message: message,
      timestamp: DateTime.now(),
    );
    _appNotifications.insert(0, notif);
    _saveToStorage();
    notifyListeners();
  }

  // List of Issued Medical Records / Prescriptions & Patient Uploaded Dental Records
  final List<Map<String, dynamic>> _medicalRecords = [];

  List<Map<String, dynamic>> get medicalRecords =>
      List.unmodifiable(_medicalRecords);

  // List of Patient Dental Records explicitly shared with the logged-in Doctor
  final List<Map<String, dynamic>> _doctorSharedRecords = [];

  List<Map<String, dynamic>> get doctorSharedRecords =>
      List.unmodifiable(_doctorSharedRecords);

  // List of Patient Health Records explicitly shared with the logged-in Clinic
  final List<Map<String, dynamic>> _clinicSharedRecords = [];

  List<Map<String, dynamic>> get clinicSharedRecords =>
      List.unmodifiable(_clinicSharedRecords);

  void addMedicalRecord(Map<String, dynamic> record) {
    final recId = (record['id'] ?? '').toString();
    if (recId.isNotEmpty) {
      final existingIdx = _medicalRecords
          .indexWhere((r) => (r['id'] ?? '').toString() == recId);
      if (existingIdx != -1) {
        _medicalRecords[existingIdx] = Map<String, dynamic>.from(record);
        _saveToStorage();
        notifyListeners();
        return;
      }
    }
    _medicalRecords.insert(0, Map<String, dynamic>.from(record));
    _saveToStorage();
    notifyListeners();
  }

  /// Upload a new Patient Dental Record (JPG, JPEG, PNG, PDF) to Supabase Storage & medical_records
  Future<Map<String, dynamic>> uploadDentalRecord({
    required String recordName,
    required String category,
    String description = '',
    String doctorName = '',
    String hospitalOrLabName = '',
    String recordDate = '',
    String captureSource = 'file_upload',
    int pageCount = 1,
    required Uint8List fileBytes,
    required String fileName,
    String? fileType,
    String? mimeType,
    void Function(double progress)? onProgress,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    final ext = (fileType != null && fileType.trim().isNotEmpty)
        ? fileType.trim().toUpperCase()
        : (fileName.contains('.')
            ? fileName.split('.').last.trim().toUpperCase()
            : '');
    final resolvedMime = (mimeType != null && mimeType.trim().isNotEmpty)
        ? mimeType.trim()
        : (ext == 'PDF'
            ? 'application/pdf'
            : (ext == 'PNG' ? 'image/png' : 'image/jpeg'));

    final res = await ApiService().uploadPatientDentalRecord(
      patientId: pId,
      patientName: currentPatient.name,
      title: recordName,
      category: category,
      description: description,
      doctorName: doctorName,
      hospitalOrLabName: hospitalOrLabName,
      recordDate: recordDate,
      captureSource: captureSource,
      pageCount: pageCount,
      fileName: fileName,
      fileType: ext,
      mimeType: resolvedMime,
      fileSize: fileBytes.length,
      fileBytes: fileBytes,
      onProgress: onProgress,
    );

    if (res['success'] == true && res['record'] is Map) {
      final recordMap = Map<String, dynamic>.from(res['record'] as Map);
      addMedicalRecord(recordMap);
    }
    return res;
  }

  /// Edit an existing Patient Dental Record's metadata (name, category, description)
  Future<Map<String, dynamic>> updateDentalRecord({
    required String recordId,
    required String recordName,
    required String category,
    String description = '',
    Uint8List? newFileBytes,
    String? newFileName,
    void Function(double progress)? onProgress,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    onProgress?.call(0.4);
    final res = await ApiService().updatePatientDentalRecord(
      recordId: recordId,
      patientId: pId,
      title: recordName,
      category: category,
      description: description,
    );
    onProgress?.call(1.0);

    if (res['success'] == true && res['record'] is Map) {
      final updatedMap = Map<String, dynamic>.from(res['record'] as Map);
      final idx = _medicalRecords
          .indexWhere((r) => (r['id'] ?? '').toString() == recordId);
      if (idx != -1) {
        _medicalRecords[idx] = updatedMap;
      } else {
        _medicalRecords.insert(0, updatedMap);
      }
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  /// Delete a Patient Dental Record (verifies ownership & deletes storage object)
  Future<Map<String, dynamic>> deleteDentalRecord({
    required String recordId,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    final res = await ApiService().deletePatientDentalRecord(
      recordId: recordId,
      patientId: pId,
    );

    if (res['success'] == true) {
      _medicalRecords
          .removeWhere((r) => (r['id'] ?? '').toString() == recordId);
      _doctorSharedRecords
          .removeWhere((r) => (r['id'] ?? '').toString() == recordId);
      _clinicSharedRecords
          .removeWhere((r) => (r['id'] ?? '').toString() == recordId);
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  /// Share one or multiple Patient Dental Records with a Favourite Doctor
  Future<Map<String, dynamic>> shareDentalRecordsWithDoctor({
    required List<String> recordIds,
    required DoctorModel doctor,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    final targetDocId = doctor.id.isNotEmpty
        ? doctor.id
        : (doctor.userId.isNotEmpty ? doctor.userId : doctor.email);

    final res = await ApiService().shareDentalRecordsWithDoctor(
      patientId: pId,
      patientName: currentPatient.name,
      recordIds: recordIds,
      doctorId: targetDocId,
      doctorUserId: doctor.userId,
      doctorName: doctor.name,
      doctorSpecialty: doctor.specialty,
      doctorClinic: doctor.clinicName,
      doctorEmail: doctor.email,
    );

    if (res['success'] == true) {
      if (res['records'] is List) {
        for (final updated in (res['records'] as List)) {
          if (updated is Map) {
            final updatedMap = Map<String, dynamic>.from(updated);
            final id = (updatedMap['id'] ?? '').toString();
            final idx = _medicalRecords
                .indexWhere((r) => (r['id'] ?? '').toString() == id);
            if (idx != -1) {
              _medicalRecords[idx] = updatedMap;
            }
          }
        }
      }
      await syncMedicalRecordsFromApi();
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  /// Revoke a Doctor's sharing permission on a Patient Dental Record
  Future<Map<String, dynamic>> revokeDentalRecordShare({
    required String recordId,
    required String doctorId,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    final res = await ApiService().revokeDentalRecordShare(
      recordId: recordId,
      patientId: pId,
      doctorId: doctorId,
    );

    if (res['success'] == true) {
      if (res['record'] is Map) {
        final updatedMap = Map<String, dynamic>.from(res['record'] as Map);
        final idx = _medicalRecords
            .indexWhere((r) => (r['id'] ?? '').toString() == recordId);
        if (idx != -1) {
          _medicalRecords[idx] = updatedMap;
        }
      }
      _doctorSharedRecords.removeWhere(
        (r) =>
            (r['id'] ?? '').toString() == recordId &&
            !ApiService.isDoctorAuthorizedForRecordMap(
              r,
              doctorId: doctorId,
            ),
      );
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  /// Share one or multiple Patient Health Records with one or multiple Favourite Clinics
  Future<Map<String, dynamic>> shareDentalRecordsWithClinics({
    required List<String> recordIds,
    required List<ClinicModel> clinics,
    bool consentConfirmed = true,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }
    if (!consentConfirmed) {
      return {
        'success': false,
        'message':
            'Explicit patient consent is required before sharing health records with a clinic.',
      };
    }
    if (clinics.isEmpty) {
      return {
        'success': false,
        'message': 'Please select at least one Favourite Clinic.'
      };
    }
    if (recordIds.isEmpty) {
      return {
        'success': false,
        'message': 'Please select at least one record to share.'
      };
    }

    final clinicPayloads = clinics.map((c) {
      final targetId = c.id.trim().isNotEmpty ? c.id.trim() : c.userId.trim();
      return <String, dynamic>{
        'clinicId': targetId,
        if (c.userId.trim().isNotEmpty) 'clinicUserId': c.userId.trim(),
        if (c.email.trim().isNotEmpty)
          'clinicEmail': c.email.trim().toLowerCase(),
        'clinicName':
            c.clinicName.trim().isNotEmpty ? c.clinicName.trim() : 'Clinic',
        'clinicLocation':
            c.location.trim().isNotEmpty ? c.location.trim() : c.city.trim(),
      };
    }).toList();

    final res = await ApiService().shareDentalRecordsWithClinics(
      patientId: pId,
      patientName: currentPatient.name,
      recordIds: recordIds,
      clinics: clinicPayloads,
      consentConfirmed: consentConfirmed,
    );

    if (res['success'] == true) {
      if (res['records'] is List) {
        for (final updated in (res['records'] as List)) {
          if (updated is Map) {
            final updatedMap = ApiService.formatMedicalRecordRow(
                Map<String, dynamic>.from(updated));
            final id = (updatedMap['id'] ?? '').toString();
            final idx = _medicalRecords
                .indexWhere((r) => (r['id'] ?? '').toString() == id);
            if (idx != -1) {
              _medicalRecords[idx] = updatedMap;
            }
          }
        }
      }
      await syncMedicalRecordsFromApi();
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  /// Revoke a Clinic's sharing permission on a Patient Health Record (never affects Doctor grants)
  Future<Map<String, dynamic>> revokeClinicRecordShare({
    required String recordId,
    required String clinicId,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Patient session not found. Please log in again.'
      };
    }

    final res = await ApiService().revokeClinicRecordShare(
      recordId: recordId,
      patientId: pId,
      clinicId: clinicId,
    );

    if (res['success'] == true) {
      if (res['record'] is Map) {
        final updatedMap = ApiService.formatMedicalRecordRow(
            Map<String, dynamic>.from(res['record'] as Map));
        final idx = _medicalRecords
            .indexWhere((r) => (r['id'] ?? '').toString() == recordId);
        if (idx != -1) {
          _medicalRecords[idx] = updatedMap;
        }
      }
      _clinicSharedRecords.removeWhere(
        (r) =>
            (r['id'] ?? '').toString() == recordId &&
            !ApiService.isClinicAuthorizedForRecordMap(
              r,
              clinicId: clinicId,
            ),
      );
      _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  // Master Registered Patients List from Supabase DB
  final List<PatientProfile> _allPatients = [];

  List<PatientProfile> get allPatients => List.unmodifiable(_allPatients);

  // ----------------------------------------------------
  @visibleForTesting
  Future<void> reloadFromStorageForTest() => _loadFromStorage();

  // Persistent SharedPreferences Storage Methods
  // ----------------------------------------------------
  Future<void> _loadFromStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Load Patient Profile — prioritize per-user profile key so logout/re-login or cold-start
      // session restore immediately recovers the authenticated patient's saved name & profile image
      // without ever leaking across different patient IDs.
      final activeId = currentPatient.id.trim();
      final sessionId =
          (SessionService().currentSession?.canonicalUserId ?? '').trim();
      final expectedId = sessionId.isNotEmpty ? sessionId : activeId;
      String? pStr = expectedId.isNotEmpty
          ? prefs.getString('dentaguru_patient_profile_$expectedId')
          : null;
      pStr ??= prefs.getString('dentaguru_patient_profile');
      if (pStr != null && pStr.isNotEmpty) {
        final parsed = PatientProfile.fromJson(jsonDecode(pStr));
        final parsedId = parsed.id.trim();
        final matchesActiveSession = expectedId.isEmpty ||
            (parsedId.isNotEmpty && parsedId == expectedId);
        if (matchesActiveSession) {
          if (activeId.isEmpty) {
            currentPatient = parsed;
          } else if (parsedId == activeId) {
            if (!currentPatient.hasValidFullName && parsed.hasValidFullName) {
              currentPatient.name = parsed.name;
            }
            if (!currentPatient.hasProfileImage && parsed.hasProfileImage) {
              currentPatient.photoBytes = parsed.photoBytes;
              currentPatient.profileImageUrl = parsed.profileImageUrl;
            }
          }
        }
      }

      // 2. Load Doctor Profile scoped to authenticated email
      final authEmail = _safeAuthUserEmail;
      String? dStr;
      if (authEmail != null && authEmail.isNotEmpty) {
        dStr = prefs.getString('dentaguru_current_doctor_$authEmail');
      }
      dStr ??= prefs.getString('dentaguru_current_doctor');

      if (dStr != null && dStr.isNotEmpty) {
        final parsedDoc = DoctorModel.fromJson(jsonDecode(dStr));
        if (authEmail == null ||
            parsedDoc.email.trim().toLowerCase() == authEmail) {
          currentDoctor = parsedDoc;
        }
      }

      // 3-5. Purge any legacy unscoped PHI disk keys from older APK builds so
      // cross-account data can never leak on shared devices or upgrades.
      unawaited(prefs.remove('dentaguru_patient_profile'));
      unawaited(prefs.remove('dentaguru_current_doctor'));
      unawaited(prefs.remove('dentaguru_requests'));
      unawaited(prefs.remove('dentaguru_dentist_assigned_requests'));
      unawaited(prefs.remove('dentaguru_medical_records'));
      unawaited(prefs.remove('dentaguru_all_patients'));
      unawaited(prefs.remove('dentaguru_app_notifications'));

      // 5b. Load Sub-Admin Session (never overwrite an already-restored Main Admin session)
      final subAdminSessionStr = prefs.getString('dentaguru_sub_admin_session');
      if (!_isAdminMode &&
          subAdminSessionStr != null &&
          subAdminSessionStr.isNotEmpty) {
        try {
          final Map<String, dynamic> saMap = jsonDecode(subAdminSessionStr);
          _isSubAdminMode = saMap['isSubAdminMode'] == true;
          _subAdminId = (saMap['id'] ?? '').toString();
          _subAdminName = (saMap['name'] ?? '').toString();
          _subAdminEmail = (saMap['email'] ?? '').toString();
          _subAdminPhone = (saMap['phone'] ?? '').toString();
          _subAdminStatus = (saMap['status'] ?? 'ACTIVE').toString();
          _subAdminPermissions.clear();
          if (saMap['permissions'] is List) {
            for (final p in saMap['permissions']) {
              if (p != null && p.toString().trim().isNotEmpty) {
                _subAdminPermissions.add(p.toString().trim().toUpperCase());
              }
            }
          }
          _subAdminDistricts.clear();
          if (saMap['assignedDistricts'] is List) {
            for (final d in saMap['assignedDistricts']) {
              if (d is Map) {
                _subAdminDistricts.add(Map<String, dynamic>.from(d));
              } else if (d != null) {
                _subAdminDistricts
                    .add({'id': d.toString(), 'name': d.toString()});
              }
            }
          }
        } catch (_) {}
      }

      final savedDistrictsJson = prefs.getString('dentaguru_districts_cache');
      if (savedDistrictsJson != null && savedDistrictsJson.isNotEmpty) {
        try {
          final List decoded = jsonDecode(savedDistrictsJson);
          _districts.clear();
          _districts.addAll(decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m)));
        } catch (_) {}
      }

      // 5b2. Load Clinic Session (never overwrite an already-restored Main Admin session)
      final clinicSessionStr = prefs.getString('dentaguru_clinic_session');
      if (!_isAdminMode &&
          clinicSessionStr != null &&
          clinicSessionStr.isNotEmpty) {
        try {
          final Map<String, dynamic> cMap = jsonDecode(clinicSessionStr);
          _isClinicMode = cMap['isClinicMode'] == true;
          _authenticatedClinicId = (cMap['id'] ?? '').toString();
          _authenticatedClinicName = (cMap['clinicName'] ?? '').toString();
          _authenticatedClinicLocation = (cMap['location'] ?? '').toString();
          _authenticatedClinicPhone = (cMap['phone'] ?? '').toString();
          _authenticatedClinicEmail = (cMap['email'] ?? '').toString();
          _authenticatedClinicIsFeatured = cMap['isFeatured'] == true;
          _authenticatedClinicFeaturedPlan =
              (cMap['featuredPlan'] ?? '').toString();
          _authenticatedClinicCoverUrl =
              (cMap['coverImageUrl'] ?? '').toString();
        } catch (_) {}
      }

      // 5c. Load My Favourite Doctors & Clinics strictly scoped to the active Patient ID (never use a global key)
      await prefs.remove('dentaguru_my_doctor_ids');
      await prefs.remove('dentaguru_my_clinic_ids');
      final pId = _resolveActivePatientId();
      _myDoctorIds.clear();
      _myDoctorsOwnerPatientId = pId;
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = pId;
      if (pId.isNotEmpty) {
        final myDocStr = prefs.getString('dentaguru_my_doctor_ids_$pId');
        if (myDocStr != null && myDocStr.isNotEmpty) {
          try {
            final List list = jsonDecode(myDocStr);
            _myDoctorIds.addAll(list
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty));
          } catch (_) {}
        }
        final myClinicStr = prefs.getString('dentaguru_my_clinic_ids_$pId');
        if (myClinicStr != null && myClinicStr.isNotEmpty) {
          try {
            final List list = jsonDecode(myClinicStr);
            _myClinicIds.addAll(list
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty));
          } catch (_) {}
        }
      }

      // 6. Sync live patients, appointments, clinics, doctors, records, specialties, and requests directly from Supabase DB API
      final savedSpecsJson = prefs.getString('dentaguru_medical_specialties');
      if (savedSpecsJson != null && savedSpecsJson.isNotEmpty) {
        try {
          final List decoded = jsonDecode(savedSpecsJson);
          final parsed = decoded
              .whereType<Map>()
              .map((m) =>
                  MedicalSpecialtyModel.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (parsed.isNotEmpty) {
            _specialties = parsed;
          }
        } catch (_) {}
      }

      final savedDeptsJson = prefs.getString('dentaguru_clinic_departments');
      if (savedDeptsJson != null && savedDeptsJson.isNotEmpty) {
        try {
          final List decoded = jsonDecode(savedDeptsJson);
          _clinicDepartments
            ..clear()
            ..addAll(decoded.map((e) => e.toString()));
        } catch (_) {}
      }

      // Only auto-sync during storage bootstrap if an authenticated session/token is already active.
      // Otherwise wait for SessionService.restoreAppSession() / dashboard init to trigger authenticated sync
      // so unauthenticated cold-start requests never fetch public-filtered data for Admin users.
      final hasActiveAuth = SessionService().currentSession != null ||
          ((_api.currentToken ?? '').trim().isNotEmpty);
      if (hasActiveAuth) {
        syncAllDataFromApi();
      }

      notifyListeners();
    } catch (e) {
      debugPrint('Error loading PatientProblemService state from storage: $e');
    }
  }

  final List<Map<String, dynamic>> _subAdmins = [];
  List<Map<String, dynamic>> get subAdmins => List.unmodifiable(_subAdmins);

  // District Management & Jurisdiction State
  static const List<Map<String, dynamic>> defaultDistrictsCatalog = [
    {
      'id': 'dist-hyd',
      'name': 'Hyderabad',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-medchal',
      'name': 'Medchal-Malkajgiri',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-rangareddy',
      'name': 'Rangareddy',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-warangal',
      'name': 'Warangal',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-karimnagar',
      'name': 'Karimnagar',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-nizamabad',
      'name': 'Nizamabad',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-adilabad',
      'name': 'Adilabad',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-khammam',
      'name': 'Khammam',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-nalgonda',
      'name': 'Nalgonda',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-mahabubnagar',
      'name': 'Mahabubnagar',
      'state': 'Telangana',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-mumbai-city',
      'name': 'Mumbai City',
      'state': 'Maharashtra',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-mumbai-sub',
      'name': 'Mumbai Suburban',
      'state': 'Maharashtra',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-pune',
      'name': 'Pune',
      'state': 'Maharashtra',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-thane',
      'name': 'Thane',
      'state': 'Maharashtra',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-bengaluru',
      'name': 'Bengaluru Urban',
      'state': 'Karnataka',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-chennai',
      'name': 'Chennai',
      'state': 'Tamil Nadu',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-delhi',
      'name': 'Delhi',
      'state': 'Delhi',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-visakhapatnam',
      'name': 'Visakhapatnam',
      'state': 'Andhra Pradesh',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-vijayawada',
      'name': 'Vijayawada',
      'state': 'Andhra Pradesh',
      'country': 'India',
      'is_active': true
    },
    {
      'id': 'dist-guntur',
      'name': 'Guntur',
      'state': 'Andhra Pradesh',
      'country': 'India',
      'is_active': true
    },
  ];

  final List<Map<String, dynamic>> _districts = [];
  List<Map<String, dynamic>> get districts => List.unmodifiable(
      _districts.isNotEmpty ? _districts : defaultDistrictsCatalog);

  final List<Map<String, dynamic>> _subAdminDistricts = [];
  List<Map<String, dynamic>> get subAdminDistricts =>
      List.unmodifiable(_subAdminDistricts);

  // Patient Assignment & Immutable Audit Trail State
  final List<Map<String, dynamic>> _assignmentHistory = [];
  List<Map<String, dynamic>> get assignmentHistory =>
      List.unmodifiable(_assignmentHistory);

  Map<String, dynamic> _assignmentStats = {};
  Map<String, dynamic> get assignmentStats =>
      Map.unmodifiable(_assignmentStats);

  final List<Map<String, dynamic>> _districtReports = [];
  List<Map<String, dynamic>> get districtReports =>
      List.unmodifiable(_districtReports);

  final List<Map<String, dynamic>> _specialtyAnalyticsReport = [];
  List<Map<String, dynamic>> get specialtyAnalyticsReport =>
      List.unmodifiable(_specialtyAnalyticsReport);

  // Sub-Admin RBAC Session State
  bool _isSubAdminMode = false;
  final Set<String> _subAdminPermissions = {};
  String _subAdminStatus = 'ACTIVE';
  String _subAdminName = '';
  String _subAdminEmail = '';
  String _subAdminPhone = '';
  String _subAdminId = '';

  bool get isSubAdminMode => _isSubAdminMode;
  Set<String> get subAdminPermissions => Set.unmodifiable(_subAdminPermissions);
  String get subAdminStatus => _subAdminStatus;
  String get subAdminName => _subAdminName;
  String get subAdminEmail => _subAdminEmail;
  String get subAdminPhone => _subAdminPhone;
  String get subAdminId => _subAdminId;

  static const Map<String, List<String>> _permissionAliases = {
    'PATIENT_VIEW': [
      'PATIENTS',
      'PATIENT_CREATE',
      'PATIENT_ADD',
      'PATIENT_EDIT',
      'PATIENT_DELETE',
      'MANAGE_PATIENTS',
      'VIEW_PATIENTS'
    ],
    'PATIENT_CREATE': ['PATIENTS', 'PATIENT_ADD', 'MANAGE_PATIENTS'],
    'PATIENT_EDIT': ['PATIENTS', 'MANAGE_PATIENTS'],
    'PATIENT_DELETE': ['PATIENTS', 'MANAGE_PATIENTS'],
    'DENTIST_VIEW': [
      'DOCTORS',
      'DOCTOR_VIEW',
      'DENTIST_VERIFY',
      'DENTIST_MANAGE',
      'DENTIST_CREATE',
      'DENTIST_EDIT',
      'VIEW_DENTISTS',
      'MANAGE_DOCTORS'
    ],
    'DENTIST_VERIFY': [
      'DOCTORS',
      'DENTIST_MANAGE',
      'DENTIST_EDIT',
      'MANAGE_DOCTORS'
    ],
    'DENTIST_MANAGE': ['DOCTORS', 'DENTIST_EDIT', 'MANAGE_DOCTORS'],
    'CLINIC_VIEW': [
      'CLINICS',
      'CLINIC_MANAGE',
      'MANAGE_CLINICS',
      'VIEW_CLINICS'
    ],
    'CLINIC_MANAGE': ['CLINICS', 'MANAGE_CLINICS'],
    'REFERRAL_VIEW': [
      'REFERRALS',
      'REFERRAL_MANAGE',
      'MANAGE_REFERRALS',
      'VIEW_REFERRALS'
    ],
    'REFERRAL_MANAGE': ['REFERRALS', 'MANAGE_REFERRALS'],
    'APPOINTMENT_VIEW': [
      'APPOINTMENTS',
      'APPOINTMENT_MANAGE',
      'MANAGE_APPOINTMENTS',
      'VIEW_APPOINTMENTS'
    ],
    'APPOINTMENT_MANAGE': ['APPOINTMENTS', 'MANAGE_APPOINTMENTS'],
    'PROBLEM_VIEW': [
      'REQUESTS',
      'PROBLEM_UPDATE',
      'ASSIGNMENT_VIEW',
      'ASSIGNMENT_CREATE',
      'MANAGE_REQUESTS',
      'VIEW_REQUESTS'
    ],
    'PROBLEM_UPDATE': ['REQUESTS', 'ASSIGNMENT_CREATE', 'MANAGE_REQUESTS'],
    'ASSIGNMENT_VIEW': [
      'REQUESTS',
      'ASSIGNMENTS',
      'ASSIGNMENT_CREATE',
      'ASSIGNMENT_HISTORY_VIEW',
      'PROBLEM_VIEW',
      'MANAGE_REQUESTS'
    ],
    'ASSIGNMENT_CREATE': [
      'REQUESTS',
      'ASSIGNMENTS',
      'PATIENT_ASSIGN',
      'PATIENT_REASSIGN',
      'MANAGE_REQUESTS'
    ],
    'REPORT_VIEW': [
      'REPORTS',
      'REPORT_ASSIGNMENT_VIEW',
      'REPORT_DISTRICT_VIEW',
      'VIEW_REPORTS',
      'MANAGE_REPORTS'
    ],
  };

  bool hasPermission(String permission) {
    if (!_isSubAdminMode) return true; // Primary admin has full access
    if (_subAdminStatus == 'INACTIVE' || _subAdminStatus == 'DEACTIVATED') {
      return false;
    }
    final pUpper = permission.trim().toUpperCase();
    if (_subAdminPermissions.contains('*') ||
        _subAdminPermissions.contains('ALL') ||
        _subAdminPermissions.contains(pUpper)) {
      return true;
    }
    final aliases = _permissionAliases[pUpper];
    if (aliases != null) {
      for (final alias in aliases) {
        if (_subAdminPermissions.contains(alias)) {
          return true;
        }
      }
    }
    return false;
  }

  static String _cleanLocationVal(String? raw) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    if (lower == 'null' ||
        lower == 'undefined' ||
        lower == '--' ||
        lower == 'not provided' ||
        lower == 'not available') {
      return '';
    }
    return s;
  }

  /// Resolves a patient's canonical district strictly from the patient's own location fields
  /// (districtId, district, city, state, pincode).
  /// Never uses doctor or clinic district as a substitute, and never guesses missing/unknown districts.
  ({
    String? districtId,
    String? districtName,
    String? state,
    String status,
    bool isVerified,
  }) resolvePatientDistrictStrict({
    String? districtId,
    String? district,
    String? city,
    String? state,
    String? pincode,
  }) {
    final rawDistrictId = _cleanLocationVal(districtId);
    final rawDistrict = _cleanLocationVal(district);
    final rawCity = _cleanLocationVal(city);
    final rawState = _cleanLocationVal(state);
    final rawPin = _cleanLocationVal(pincode);

    final dIdLower = rawDistrictId.toLowerCase();
    final dLower = rawDistrict.toLowerCase();
    final cLower = rawCity.toLowerCase();
    final sLower = rawState.toLowerCase();

    final activeDistricts = <Map<String, dynamic>>[
      ...districts.where((d) => d['is_active'] != false),
    ];
    // Always include assigned Sub-Admin districts so real DB district UUIDs (e.g., Khammam) are recognized immediately.
    for (final sd in _subAdminDistricts) {
      final sdId =
          _cleanLocationVal((sd['id'] ?? sd['district_id'] ?? '').toString())
              .toLowerCase();
      final sdName = _cleanLocationVal(
              (sd['name'] ?? sd['district_name'] ?? '').toString())
          .toLowerCase();
      final exists = activeDistricts.any((d) {
        final id = _cleanLocationVal((d['id'] ?? '').toString()).toLowerCase();
        final name = _cleanLocationVal(
                (d['name'] ?? d['district_name'] ?? '').toString())
            .toLowerCase();
        return (sdId.isNotEmpty && id == sdId) ||
            (sdName.isNotEmpty && name == sdName);
      });
      if (!exists && (sdId.isNotEmpty || sdName.isNotEmpty)) {
        activeDistricts.add(sd);
      }
    }

    ({
      String? districtId,
      String? districtName,
      String? state,
      String status,
      bool isVerified,
    }) buildResult(Map<String, dynamic>? matched) {
      if (matched == null || matched['is_active'] == false) {
        return (
          districtId: null,
          districtName: null,
          state: rawState.isNotEmpty ? rawState : null,
          status: 'PENDING_ADMIN_REVIEW',
          isVerified: false,
        );
      }
      final mState = _cleanLocationVal((matched['state'] ?? '').toString());
      final mId = _cleanLocationVal(
          (matched['id'] ?? matched['district_id'] ?? '').toString());
      final mName = _cleanLocationVal(
          (matched['name'] ?? matched['district_name'] ?? '').toString());
      if (sLower.isNotEmpty &&
          mState.isNotEmpty &&
          mState.toLowerCase() != sLower &&
          sLower != mName.toLowerCase()) {
        return (
          districtId: null,
          districtName: null,
          state: rawState.isNotEmpty ? rawState : null,
          status: 'PENDING_ADMIN_REVIEW',
          isVerified: false,
        );
      }
      if (mId.isEmpty || mName.isEmpty) {
        return (
          districtId: null,
          districtName: null,
          state: rawState.isNotEmpty ? rawState : null,
          status: 'PENDING_ADMIN_REVIEW',
          isVerified: false,
        );
      }
      return (
        districtId: mId,
        districtName: mName,
        state: mState.isNotEmpty
            ? mState
            : (rawState.isNotEmpty ? rawState : null),
        status: 'IDENTIFIED',
        isVerified: true,
      );
    }

    Map<String, dynamic>? findByName(String targetName) {
      final t = targetName.toLowerCase();
      for (final d in activeDistricts) {
        if ((d['name'] ?? d['district_name'] ?? '')
                .toString()
                .trim()
                .toLowerCase() ==
            t) {
          return d;
        }
      }
      return null;
    }

    // 0. Explicit districtId match (strict: never guess if invalid)
    if (dIdLower.isNotEmpty) {
      for (final d in activeDistricts) {
        final id = (d['id'] ?? '').toString().trim().toLowerCase();
        final name = (d['name'] ?? d['district_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (id == dIdLower || name == dIdLower) {
          return buildResult(d);
        }
      }
      return buildResult(null);
    }

    // 1. Explicit district name match (strict: never guess if unknown)
    if (dLower.isNotEmpty) {
      for (final d in activeDistricts) {
        final id = (d['id'] ?? '').toString().trim().toLowerCase();
        final name = (d['name'] ?? d['district_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (name == dLower || id == dLower) {
          return buildResult(d);
        }
      }
      return buildResult(null);
    }

    // 2. City name match
    if (cLower.isNotEmpty) {
      for (final d in activeDistricts) {
        final id = (d['id'] ?? '').toString().trim().toLowerCase();
        final name = (d['name'] ?? d['district_name'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (name == cLower || id == cLower) {
          return buildResult(d);
        }
      }
      if (cLower.contains('hyderabad')) {
        return buildResult(findByName('Hyderabad'));
      }
      if (cLower.contains('secunderabad') ||
          cLower.contains('medchal') ||
          cLower.contains('malkajgiri')) {
        return buildResult(findByName('Medchal-Malkajgiri'));
      }
      if (cLower.contains('rangareddy') ||
          cLower.contains('cyberabad') ||
          cLower.contains('gachibowli') ||
          cLower.contains('madhapur')) {
        return buildResult(findByName('Rangareddy'));
      }
      if (cLower.contains('warangal') ||
          cLower.contains('hanamkonda') ||
          cLower.contains('kazipet')) {
        return buildResult(findByName('Warangal'));
      }
      if (cLower.contains('karimnagar')) {
        return buildResult(findByName('Karimnagar'));
      }
      if (cLower.contains('nizamabad')) {
        return buildResult(findByName('Nizamabad'));
      }
      if (cLower.contains('adilabad')) {
        return buildResult(findByName('Adilabad'));
      }
      if (cLower.contains('visakhapatnam') || cLower.contains('vizag')) {
        return buildResult(findByName('Visakhapatnam'));
      }
      if (cLower.contains('vijayawada')) {
        return buildResult(findByName('Vijayawada'));
      }
      if (cLower.contains('guntur')) return buildResult(findByName('Guntur'));
      if (cLower.contains('mumbai') ||
          cLower.contains('bandra') ||
          cLower.contains('andheri') ||
          cLower.contains('juhu') ||
          cLower.contains('borivali')) {
        return buildResult(findByName('Mumbai Suburban'));
      }
      if (cLower.contains('colaba') ||
          cLower.contains('dadar') ||
          cLower.contains('nariman')) {
        return buildResult(findByName('Mumbai City'));
      }
      if (cLower.contains('pune')) return buildResult(findByName('Pune'));
      if (cLower.contains('thane')) return buildResult(findByName('Thane'));
      if (cLower.contains('bengaluru') || cLower.contains('bangalore')) {
        return buildResult(findByName('Bengaluru Urban'));
      }
      if (cLower.contains('chennai') || cLower.contains('madras')) {
        return buildResult(findByName('Chennai'));
      }
      if (cLower.contains('delhi')) return buildResult(findByName('Delhi'));
      // City was provided as an unrecognized location -> do not guess from pincode
      return buildResult(null);
    }

    // 3. Valid 6-digit Indian Pincode prefix match
    if (RegExp(r'^\d{6}$').hasMatch(rawPin)) {
      final prefix = rawPin.substring(0, 3);
      switch (prefix) {
        case '500':
          return buildResult(findByName('Hyderabad'));
        case '506':
          return buildResult(findByName('Warangal'));
        case '507':
          return buildResult(findByName('Khammam'));
        case '505':
          return buildResult(findByName('Karimnagar'));
        case '503':
          return buildResult(findByName('Nizamabad'));
        case '504':
          return buildResult(findByName('Adilabad'));
        case '530':
          return buildResult(findByName('Visakhapatnam'));
        case '520':
          return buildResult(findByName('Vijayawada'));
        case '522':
          return buildResult(findByName('Guntur'));
        case '400':
          return buildResult(findByName('Mumbai Suburban'));
        case '411':
          return buildResult(findByName('Pune'));
        case '560':
          return buildResult(findByName('Bengaluru Urban'));
        case '600':
          return buildResult(findByName('Chennai'));
        case '110':
          return buildResult(findByName('Delhi'));
      }
    }

    return buildResult(null);
  }

  /// Canonical lowercase district IDs assigned to the active Sub-Admin session.
  Set<String> get subAdminAssignedDistrictIds {
    final ids = <String>{};
    for (final d in _subAdminDistricts) {
      final rawId = _cleanLocationVal(
          (d['id'] ?? d['district_id'] ?? d['districtId'] ?? '').toString());
      final rawName = _cleanLocationVal(
          (d['name'] ?? d['district_name'] ?? d['districtName'] ?? '')
              .toString());
      if (rawId.isNotEmpty) {
        final resolved = resolvePatientDistrictStrict(districtId: rawId);
        ids.add((resolved.districtId ?? rawId).toLowerCase());
      } else if (rawName.isNotEmpty) {
        final resolved = resolvePatientDistrictStrict(district: rawName);
        if (resolved.districtId != null && resolved.districtId!.isNotEmpty) {
          ids.add(resolved.districtId!.toLowerCase());
        }
      }
    }
    return ids;
  }

  /// Check whether the current user (Sub-Admin or Main Admin) has jurisdiction over a district.
  /// Strict rule: Sub-Admin with 0 assigned districts OR missing/unverified district is ALWAYS denied.
  bool canAccessDistrict(String? districtIdOrName) {
    if (!_isSubAdminMode) return true; // Main Admin has global jurisdiction
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;
    final clean = _cleanLocationVal(districtIdOrName);
    if (clean.isEmpty) return false;
    final byId = resolvePatientDistrictStrict(districtId: clean);
    if (byId.isVerified && byId.districtId != null) {
      return assignedIds.contains(byId.districtId!.toLowerCase());
    }
    final byName = resolvePatientDistrictStrict(district: clean);
    if (byName.isVerified && byName.districtId != null) {
      return assignedIds.contains(byName.districtId!.toLowerCase());
    }
    return false;
  }

  /// Strictly checks if the signed-in role can view/access a patient record.
  /// Uses ONLY the patient's own location fields; rejects missing/invalid district for Sub-Admins.
  bool isPatientAllowedForCurrentRole(PatientProfile p) {
    if (!_isSubAdminMode) return true;
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;
    if ((p.districtIdentificationStatus ?? '').trim().toUpperCase() ==
            'PENDING_ADMIN_REVIEW' &&
        _cleanLocationVal(p.districtId).isEmpty &&
        _cleanLocationVal(p.district).isEmpty) {
      return false;
    }
    final resolved = resolvePatientDistrictStrict(
      districtId: p.districtId,
      district: p.district,
      city: p.city,
      state: p.state,
      pincode: p.pincode,
    );
    if (!resolved.isVerified || resolved.districtId == null) return false;
    return assignedIds.contains(resolved.districtId!.toLowerCase());
  }

  /// Get patients filtered strictly by Sub-Admin assigned district IDs.
  List<PatientProfile> getPatientsForCurrentRole() {
    if (!_isSubAdminMode) {
      return allPatients;
    }
    return allPatients.where(isPatientAllowedForCurrentRole).toList();
  }

  /// Resolves a clinic's district using explicit districtId/district/city/pincode or exact word-boundary location match.
  bool isClinicAllowedForCurrentRole(ClinicModel c) {
    if (!_isSubAdminMode) return true;
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;
    final direct = resolvePatientDistrictStrict(
      districtId: c.districtId,
      district: c.district,
      city: c.city,
      state: c.state,
      pincode: c.pincode,
    );
    if (direct.isVerified && direct.districtId != null) {
      return assignedIds.contains(direct.districtId!.toLowerCase());
    }
    final rawLoc = [c.location, c.clinicAddress]
        .where((s) => s.trim().isNotEmpty)
        .join(', ');
    if (rawLoc.isNotEmpty) {
      final catalog = <Map<String, dynamic>>[
        ...districts,
        ..._subAdminDistricts
      ];
      for (final d in catalog) {
        final dName = _cleanLocationVal(
            (d['name'] ?? d['district_name'] ?? '').toString());
        final dId =
            _cleanLocationVal((d['id'] ?? d['district_id'] ?? '').toString());
        if (dName.length < 3 || dId.isEmpty) continue;
        final escaped = RegExp.escape(dName);
        if (RegExp('(^|[\\s,\\-\\/\\(])$escaped(\$|[\\s,\\-\\/\\)])',
                caseSensitive: false)
            .hasMatch(rawLoc)) {
          return assignedIds.contains(dId.toLowerCase());
        }
      }
    }
    return false;
  }

  /// Get clinics filtered strictly by Sub-Admin assigned district IDs.
  List<ClinicModel> getClinicsForCurrentRole() {
    if (!_isSubAdminMode) {
      return allClinics;
    }
    return allClinics.where(isClinicAllowedForCurrentRole).toList();
  }

  /// Get dentists filtered strictly by Sub-Admin assigned districts (via doctor district_id/location or linked clinic).
  List<DoctorModel> getDentistsForCurrentRole() {
    if (!_isSubAdminMode) {
      return allDoctors;
    }
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return const <DoctorModel>[];
    final clinicById = <String, ClinicModel>{
      for (final c in allClinics)
        if (c.id.trim().isNotEmpty) c.id.trim(): c,
    };
    return allDoctors.where((d) {
      final resolved = resolvePatientDistrictStrict(
        districtId: d.districtId,
        district: d.district,
        city: d.city,
        state: d.state,
        pincode: d.pincode,
      );
      if (resolved.isVerified && resolved.districtId != null) {
        return assignedIds.contains(resolved.districtId!.toLowerCase());
      }
      if (d.clinicId.trim().isNotEmpty) {
        final linked = clinicById[d.clinicId.trim()];
        if (linked != null && isClinicAllowedForCurrentRole(linked)) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  PatientProfile? _findMatchingPatientForRecord(
      {String? patientId, String? patientPhone}) {
    final cleanId = _cleanLocationVal(patientId);
    final rawDigits = (patientPhone ?? '').replaceAll(RegExp(r'\D'), '');
    final phone10 = rawDigits.length >= 10
        ? rawDigits.substring(rawDigits.length - 10)
        : rawDigits;
    for (final p in allPatients) {
      if (cleanId.isNotEmpty && p.id.trim() == cleanId) return p;
      if (phone10.length == 10) {
        final pDigits = p.phone.replaceAll(RegExp(r'\D'), '');
        final p10 = pDigits.length >= 10
            ? pDigits.substring(pDigits.length - 10)
            : pDigits;
        if (p10 == phone10) return p;
      }
    }
    return null;
  }

  /// Checks whether a patient consultation request belongs to an authorized patient district.
  /// Never substitutes doctor or clinic district!
  bool isRequestAllowedForCurrentRole(PatientConsultationRequest r) {
    if (!_isSubAdminMode) return true;
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;

    final matchedPatient = _findMatchingPatientForRecord(
      patientId: r.patientId,
      patientPhone: r.patientPhone,
    );
    final resolved = resolvePatientDistrictStrict(
      districtId: _cleanLocationVal(r.districtId).isNotEmpty
          ? r.districtId
          : matchedPatient?.districtId,
      district: _cleanLocationVal(r.district).isNotEmpty
          ? r.district
          : matchedPatient?.district,
      city:
          _cleanLocationVal(r.city).isNotEmpty ? r.city : matchedPatient?.city,
      state: _cleanLocationVal(r.state).isNotEmpty
          ? r.state
          : matchedPatient?.state,
      pincode: _cleanLocationVal(r.pincode).isNotEmpty
          ? r.pincode
          : matchedPatient?.pincode,
    );
    if (!resolved.isVerified || resolved.districtId == null) return false;
    return assignedIds.contains(resolved.districtId!.toLowerCase());
  }

  /// Get patient problem requests filtered strictly by Sub-Admin assigned district IDs.
  List<PatientConsultationRequest> getRequestsForCurrentRole() {
    if (!_isSubAdminMode) {
      return requests;
    }
    return requests.where(isRequestAllowedForCurrentRole).toList();
  }

  /// Checks whether a patient referral involves a patient in the Sub-Admin's assigned district(s).
  /// Never uses referring/referred doctor or clinic district as a substitute!
  bool isReferralAllowedForCurrentRole(PatientReferral ref) {
    if (!_isSubAdminMode) return true;
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;

    final matchedReferred = _findMatchingPatientForRecord(
      patientId: ref.referredPatientId,
      patientPhone: ref.referredPatientMobile,
    );
    final resolved = resolvePatientDistrictStrict(
      districtId: _cleanLocationVal(ref.patientDistrictId).isNotEmpty
          ? ref.patientDistrictId
          : matchedReferred?.districtId,
      district: _cleanLocationVal(ref.referredPatientDistrict).isNotEmpty
          ? ref.referredPatientDistrict
          : matchedReferred?.district,
      city: _cleanLocationVal(ref.referredPatientCity).isNotEmpty
          ? ref.referredPatientCity
          : matchedReferred?.city,
      state: _cleanLocationVal(ref.referredPatientState).isNotEmpty
          ? ref.referredPatientState
          : matchedReferred?.state,
      pincode: _cleanLocationVal(ref.referredPatientPincode).isNotEmpty
          ? ref.referredPatientPincode
          : matchedReferred?.pincode,
    );
    if (!resolved.isVerified || resolved.districtId == null) return false;
    return assignedIds.contains(resolved.districtId!.toLowerCase());
  }

  /// Get referrals filtered strictly by Sub-Admin assigned district IDs.
  List<PatientReferral> getReferralsForCurrentRole() {
    if (!_isSubAdminMode) {
      return adminPatientReferrals;
    }
    return adminPatientReferrals
        .where(isReferralAllowedForCurrentRole)
        .toList();
  }

  /// Generic strict check for appointments / records associated with a patient.
  bool isPatientRecordOrAppointmentAllowed({
    String? patientId,
    String? patientPhone,
    String? districtId,
    String? district,
    String? city,
    String? state,
    String? pincode,
  }) {
    if (!_isSubAdminMode) return true;
    final assignedIds = subAdminAssignedDistrictIds;
    if (assignedIds.isEmpty) return false;

    final matchedPatient = _findMatchingPatientForRecord(
      patientId: patientId,
      patientPhone: patientPhone,
    );
    final resolved = resolvePatientDistrictStrict(
      districtId: _cleanLocationVal(districtId).isNotEmpty
          ? districtId
          : matchedPatient?.districtId,
      district: _cleanLocationVal(district).isNotEmpty
          ? district
          : matchedPatient?.district,
      city: _cleanLocationVal(city).isNotEmpty ? city : matchedPatient?.city,
      state:
          _cleanLocationVal(state).isNotEmpty ? state : matchedPatient?.state,
      pincode: _cleanLocationVal(pincode).isNotEmpty
          ? pincode
          : matchedPatient?.pincode,
    );
    if (!resolved.isVerified || resolved.districtId == null) return false;
    return assignedIds.contains(resolved.districtId!.toLowerCase());
  }

  Map<String, dynamic> _normalizeSubAdminDistrictEntry(dynamic raw) {
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final rawId = _cleanLocationVal(
          (map['id'] ?? map['district_id'] ?? map['districtId'] ?? '')
              .toString());
      final rawName = _cleanLocationVal(
          (map['name'] ?? map['district_name'] ?? map['districtName'] ?? '')
              .toString());
      final resolved = rawId.isNotEmpty
          ? resolvePatientDistrictStrict(districtId: rawId)
          : resolvePatientDistrictStrict(district: rawName);
      if (resolved.isVerified && resolved.districtId != null) {
        return {
          ...map,
          'id': resolved.districtId,
          'name': resolved.districtName ?? rawName,
          if ((resolved.state ?? '').isNotEmpty) 'state': resolved.state,
        };
      }
      return map;
    }
    final rawStr = _cleanLocationVal(raw?.toString());
    final resolved = resolvePatientDistrictStrict(districtId: rawStr);
    if (resolved.isVerified && resolved.districtId != null) {
      return {
        'id': resolved.districtId,
        'name': resolved.districtName ?? rawStr,
        if ((resolved.state ?? '').isNotEmpty) 'state': resolved.state,
      };
    }
    return {'id': rawStr, 'name': rawStr};
  }

  void setSubAdminSession({
    required String id,
    required String name,
    required String email,
    required String phone,
    required List<String> permissions,
    List<dynamic>? assignedDistricts,
    String status = 'ACTIVE',
  }) {
    _isSubAdminMode = true;
    _isAdminMode = false;
    _subAdminId = id.trim();
    _subAdminName = name.trim();
    _subAdminEmail = email.trim();
    _subAdminPhone = phone.trim();
    _subAdminStatus = status.trim().toUpperCase();
    _subAdminPermissions.clear();
    for (final p in permissions) {
      if (p.trim().isNotEmpty) {
        _subAdminPermissions.add(p.trim().toUpperCase());
      }
    }
    _subAdminDistricts.clear();
    if (assignedDistricts != null) {
      final seenIds = <String>{};
      for (final d in assignedDistricts) {
        if (d == null) continue;
        final norm = _normalizeSubAdminDistrictEntry(d);
        final normId = (norm['id'] ?? '').toString().trim().toLowerCase();
        if (normId.isNotEmpty && seenIds.add(normId)) {
          _subAdminDistricts.add(norm);
        }
      }
    }
    _saveToStorage();
    notifyListeners();
  }

  void clearSubAdminSession() {
    _isSubAdminMode = false;
    _subAdminId = '';
    _subAdminName = '';
    _subAdminEmail = '';
    _subAdminPhone = '';
    _subAdminStatus = 'ACTIVE';
    _subAdminPermissions.clear();
    _subAdminDistricts.clear();
    _saveToStorage();
    notifyListeners();
  }

  // Clinic Session State & Per-Clinic Visual Cache
  bool _isClinicMode = false;
  String _authenticatedClinicId = '';
  String _authenticatedClinicName = '';
  String _authenticatedClinicLocation = '';
  String _authenticatedClinicPhone = '';
  String _authenticatedClinicEmail = '';
  bool _authenticatedClinicIsFeatured = false;
  String _authenticatedClinicFeaturedPlan = '';
  String _authenticatedClinicCoverUrl = '';
  Uint8List? _authenticatedClinicCoverBytes;
  final Map<String, Uint8List> _clinicCoverBytesByKey = {};
  final Map<String, String> _clinicCoverUrlByKey = {};
  final Map<String, bool> _clinicFeaturedByKey = {};
  final Map<String, String> _clinicFeaturedPlanByKey = {};

  bool get isClinicMode => _isClinicMode;
  String get authenticatedClinicId => _authenticatedClinicId;
  String get authenticatedClinicName => _authenticatedClinicName;
  String get authenticatedClinicLocation => _authenticatedClinicLocation;
  String get authenticatedClinicPhone => _authenticatedClinicPhone;
  String get authenticatedClinicEmail => _authenticatedClinicEmail;
  bool get authenticatedClinicIsFeatured => _authenticatedClinicIsFeatured;
  String get authenticatedClinicFeaturedPlan =>
      _authenticatedClinicFeaturedPlan;
  String get authenticatedClinicCoverUrl => _authenticatedClinicCoverUrl;
  Uint8List? get authenticatedClinicCoverBytes =>
      _authenticatedClinicCoverBytes;

  void setAuthenticatedClinicSession({
    String? id,
    required String clinicName,
    String location = '',
    String? phone,
    String? email,
    bool? isFeatured,
    String? featuredPlan,
    String? coverImageUrl,
    Uint8List? coverImageBytes,
    List<String>? departments,
    List<String>? departmentIds,
  }) {
    final cleanName = clinicName.trim();
    final cleanId = (id ?? '').trim();
    final bool isSwitchingClinic = (cleanId.isNotEmpty &&
            _authenticatedClinicId.isNotEmpty &&
            cleanId != _authenticatedClinicId) ||
        (cleanId.isEmpty &&
            cleanName.isNotEmpty &&
            _authenticatedClinicName.isNotEmpty &&
            cleanName.toLowerCase() != _authenticatedClinicName.toLowerCase());

    if (isSwitchingClinic) {
      _authenticatedClinicId = '';
      _authenticatedClinicName = '';
      _authenticatedClinicLocation = '';
      _authenticatedClinicPhone = '';
      _authenticatedClinicEmail = '';
      _authenticatedClinicIsFeatured = false;
      _authenticatedClinicFeaturedPlan = '';
      _authenticatedClinicCoverUrl = '';
      _authenticatedClinicCoverBytes = null;
    }

    _isClinicMode = true;
    if (cleanId.isNotEmpty) _authenticatedClinicId = cleanId;
    if (cleanName.isNotEmpty && !_isPlaceholderClinicName(cleanName)) {
      _authenticatedClinicName = cleanName;
    }
    if (location.trim().isNotEmpty) {
      _authenticatedClinicLocation = location.trim();
    }
    if (phone != null && phone.trim().isNotEmpty) {
      _authenticatedClinicPhone = phone.trim();
    }
    if (email != null && email.trim().isNotEmpty) {
      _authenticatedClinicEmail = email.trim();
    }
    if (isFeatured != null) _authenticatedClinicIsFeatured = isFeatured;
    if (featuredPlan != null && featuredPlan.trim().isNotEmpty) {
      _authenticatedClinicFeaturedPlan = featuredPlan.trim();
    }
    if (coverImageUrl != null && coverImageUrl.trim().isNotEmpty) {
      _authenticatedClinicCoverUrl = coverImageUrl.trim();
    }
    if (coverImageBytes != null) {
      _authenticatedClinicCoverBytes = coverImageBytes;
    }

    final cacheKey = (cleanId.isNotEmpty ? cleanId : cleanName).toLowerCase();
    if (cacheKey.isNotEmpty) {
      if (coverImageBytes != null) {
        _clinicCoverBytesByKey[cacheKey] = coverImageBytes;
      }
      if (coverImageUrl != null && coverImageUrl.trim().isNotEmpty) {
        _clinicCoverUrlByKey[cacheKey] = coverImageUrl.trim();
      }
      if (isFeatured != null) _clinicFeaturedByKey[cacheKey] = isFeatured;
      if (featuredPlan != null && featuredPlan.trim().isNotEmpty) {
        _clinicFeaturedPlanByKey[cacheKey] = featuredPlan.trim();
      }
    }

    if (cleanName.isNotEmpty) {
      final existingIdx = _allClinics.indexWhere((c) =>
          (cleanId.isNotEmpty && c.id == cleanId) ||
          c.clinicName.trim().toLowerCase() == cleanName.toLowerCase());
      if (existingIdx != -1) {
        final existing = _allClinics[existingIdx];
        if (_authenticatedClinicLocation.isEmpty &&
            existing.location.isNotEmpty) {
          _authenticatedClinicLocation = existing.location;
        }
        _allClinics[existingIdx] = ClinicModel(
          id: existing.id,
          userId: existing.userId,
          clinicName: cleanName,
          location: _authenticatedClinicLocation.isNotEmpty
              ? _authenticatedClinicLocation
              : existing.location,
          phone: _authenticatedClinicPhone.isNotEmpty
              ? _authenticatedClinicPhone
              : existing.phone,
          coverImageUrl: _authenticatedClinicCoverUrl.isNotEmpty
              ? _authenticatedClinicCoverUrl
              : existing.coverImageUrl,
          isFeatured: isFeatured ?? existing.isFeatured,
          featuredPlan: _authenticatedClinicFeaturedPlan.isNotEmpty
              ? _authenticatedClinicFeaturedPlan
              : existing.featuredPlan,
          rating: existing.rating,
          reviewsCount: existing.reviewsCount,
          verified: existing.verified,
          verificationStatus: existing.verificationStatus,
          services: (departments != null && departments.isNotEmpty)
              ? departments
              : existing.services,
          departmentIds: (departmentIds != null && departmentIds.isNotEmpty)
              ? departmentIds
              : existing.departmentIds,
          pricing: existing.pricing,
        );
      } else {
        _allClinics.insert(
          0,
          ClinicModel(
            id: cleanId.isNotEmpty
                ? cleanId
                : 'CLN-${DateTime.now().millisecondsSinceEpoch}',
            clinicName: cleanName,
            location: _authenticatedClinicLocation,
            phone: _authenticatedClinicPhone,
            coverImageUrl: _authenticatedClinicCoverUrl,
            isFeatured: _authenticatedClinicIsFeatured,
            featuredPlan: _authenticatedClinicFeaturedPlan,
            services: departments ?? const [],
            departmentIds: departmentIds ?? const [],
            verified: true,
            verificationStatus: 'VERIFIED',
          ),
        );
      }
    }

    _saveToStorage();
    notifyListeners();
  }

  Future<void> clearClinicSession() async {
    _isClinicMode = false;
    _authenticatedClinicId = '';
    _authenticatedClinicName = '';
    _authenticatedClinicLocation = '';
    _authenticatedClinicPhone = '';
    _authenticatedClinicEmail = '';
    _authenticatedClinicIsFeatured = false;
    _authenticatedClinicFeaturedPlan = '';
    _authenticatedClinicCoverUrl = '';
    _authenticatedClinicCoverBytes = null;
    _clinicFavouriteDoctors.clear();
    _clinicFavouriteDoctorIds.clear();
    _clinicFavouriteDoctorsOwnerId = '';
    _clinicFavouriteDoctorsError = null;
    _lastClinicFavouriteDoctorActionError = null;
    _clinicFavouriteClinicIds.clear();
    _clinicFavouriteClinicsOwnerId = '';
    _clinicFavouriteClinicsError = null;
    _lastClinicFavouriteClinicActionError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('dentaguru_clinic_session');
    } catch (_) {}
    notifyListeners();
  }

  Future<void>? _syncAllInFlight;
  bool _syncAllInFlightWasAdmin = false;
  int _doctorsSyncSeq = 0;
  final Map<String, Future<void>> _inFlightSyncs = <String, Future<void>>{};

  Future<void> _dedupSync(String key, Future<void> Function() task) {
    final existing = _inFlightSyncs[key];
    if (existing != null) return existing;
    final future = task();
    _inFlightSyncs[key] = future;
    future.whenComplete(() {
      if (identical(_inFlightSyncs[key], future)) {
        _inFlightSyncs.remove(key);
      }
    });
    return future;
  }

  bool get _isEffectiveAdminContext {
    final sessRoleLower =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    return _isAdminMode ||
        _isSubAdminMode ||
        sessRoleLower.contains('admin') ||
        sessRoleLower.contains('coordinator');
  }

  Future<void> syncAllDataFromApi({bool forceRefresh = false}) {
    final currentIsAdmin = _isEffectiveAdminContext;
    if (_syncAllInFlight != null &&
        !forceRefresh &&
        _syncAllInFlightWasAdmin == currentIsAdmin) {
      return _syncAllInFlight!;
    }
    _syncAllInFlightWasAdmin = currentIsAdmin;
    final future = _runSyncAllDataFromApi(
      isAdminContext: currentIsAdmin,
      forceRefresh: forceRefresh,
    );
    _syncAllInFlight = future;
    future.whenComplete(() {
      if (identical(_syncAllInFlight, future)) {
        _syncAllInFlight = null;
      }
    });
    return future;
  }

  Future<void> _runSyncAllDataFromApi({
    bool? isAdminContext,
    bool forceRefresh = false,
  }) async {
    try {
      final effectiveAdmin = isAdminContext ?? _isEffectiveAdminContext;
      final sessRoleLower =
          (SessionService().currentSession?.role ?? '').trim().toLowerCase();
      final isAdminOrSubAdmin = effectiveAdmin ||
          _isAdminMode ||
          _isSubAdminMode ||
          sessRoleLower.contains('admin') ||
          sessRoleLower.contains('coordinator');
      final isDoctorSession = !isAdminOrSubAdmin &&
          (_isDentistMode ||
              sessRoleLower == 'doctor' ||
              sessRoleLower == 'dentist');
      final isClinicSession = !isAdminOrSubAdmin &&
          (_isClinicMode || sessRoleLower.contains('clinic'));
      final isPatientSession = !isAdminOrSubAdmin &&
          !isDoctorSession &&
          !isClinicSession &&
          sessRoleLower == 'patient';

      final String? explicitNotifRole = isPatientSession
          ? 'Patient'
          : (isDoctorSession
              ? 'Dentist'
              : (isClinicSession
                  ? 'Clinic'
                  : (isAdminOrSubAdmin ? 'Admin' : null)));

      // Run all independent sync requests concurrently in a single batch so
      // appointments, requests, and referrals don't wait behind the full doctor list.
      await Future.wait([
        syncNotificationsFromApi(role: explicitNotifRole),
        syncSpecialtiesFromApi(),
        if (isAdminOrSubAdmin) syncPatientsFromApi(),
        if (isPatientSession) syncCurrentPatientProfileFromApi(),
        syncClinicsFromApi(),
        syncSponsoredAdsFromApi(),
        syncDoctorsFromApi(
            adminView: isAdminOrSubAdmin, forceRefresh: forceRefresh),
        syncMedicalRecordsFromApi(),
        if (isAdminOrSubAdmin) syncSubAdminsFromApi(),
        if (isAdminOrSubAdmin) syncDistrictsFromApi(),
        if (isPatientSession) syncMyDoctorsFromApi(),
        if (isPatientSession) syncMyFavouriteClinicsFromApi(),
        syncAppointmentsFromApi(),
        syncProblemRequestsFromApi(),
        if (isDoctorSession || isAdminOrSubAdmin)
          syncDentistAssignedRequestsFromApi(),
        if (isDoctorSession) syncDoctorOwnedPatientsFromApi(),
        if (isDoctorSession) syncDoctorFavouriteDoctorsFromApi(),
        if (isDoctorSession) syncDoctorFavouriteClinicsFromApi(),
        if (isPatientSession || isDoctorSession) syncReferralsFromApi(),
        if (isDoctorSession) syncDoctorReferralsFromApi(),
        if (isAdminOrSubAdmin) syncAdminReferralsFromApi(),
        if (isClinicSession) ...[
          syncClinicReferralsFromApi(),
          syncClinicFavouriteDoctorsFromApi(),
          syncClinicFavouriteClinicsFromApi(),
          syncClinicSharedRecordsFromApi(),
        ],
        if (isAdminOrSubAdmin) syncAssignmentStatsFromApi(),
        if (isAdminOrSubAdmin) syncAssignmentHistoryFromApi(),
        if (isAdminOrSubAdmin) syncDistrictReportsFromApi(),
        if (isAdminOrSubAdmin && !_isSubAdminMode)
          syncSpecialtyAnalyticsFromApi(),
        if (_isSubAdminMode && _subAdminId.isNotEmpty)
          syncCurrentSubAdminDistrictsFromApi(),
      ]);
    } catch (e) {
      debugPrint('Error in syncAllDataFromApi: $e');
    }
  }

  Future<void> syncSubAdminsFromApi() async {
    try {
      final api = ApiService();
      final list = await api.fetchSubAdmins();
      if (list.isEmpty && !api.lastFetchSubAdminsSucceeded) {
        return;
      }
      final seenIds = <String>{};
      final seenEmails = <String>{};
      final seenPhones = <String>{};
      final fresh = <Map<String, dynamic>>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final item = Map<String, dynamic>.from(raw);
        final id = (item['id'] ?? '').toString().trim();
        final email = (item['email'] ?? '').toString().trim().toLowerCase();
        final phoneDigits =
            (item['phone'] ?? '').toString().replaceAll(RegExp(r'\D'), '');
        final phone10 = phoneDigits.length >= 10
            ? phoneDigits.substring(phoneDigits.length - 10)
            : phoneDigits;
        if (id.isNotEmpty && !seenIds.add(id)) continue;
        if (email.isNotEmpty && !seenEmails.add(email)) continue;
        if (phone10.length >= 10 && !seenPhones.add(phone10)) continue;
        final rawStatus =
            (item['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
        item['status'] = (rawStatus == 'DEACTIVATED' || rawStatus == 'DISABLED')
            ? 'INACTIVE'
            : rawStatus;
        fresh.add(item);
      }
      _subAdmins
        ..clear()
        ..addAll(fresh);
      notifyListeners();
    } catch (e) {
      debugPrint('Sync sub-admins error: $e');
    }
  }

  Future<void> syncDistrictsFromApi() async {
    if (_isSubAdminMode && !_isAdminMode) {
      await syncCurrentSubAdminDistrictsFromApi();
      // Also hydrate public active districts catalog so real DB district UUIDs (e.g., Khammam) are available for strict district resolution.
      try {
        final publicList = await ApiService().fetchPublicDistricts();
        final combined = <dynamic>[...publicList, ..._subAdminDistricts];
        if (combined.isNotEmpty) {
          final seenIds = <String>{};
          final seenNames = <String>{};
          final fresh = <Map<String, dynamic>>[];
          for (final raw in combined) {
            if (raw is! Map) continue;
            final item = Map<String, dynamic>.from(raw);
            final id =
                (item['id'] ?? item['district_id'] ?? '').toString().trim();
            final name = (item['name'] ?? item['district_name'] ?? '')
                .toString()
                .trim()
                .toLowerCase();
            if (id.isNotEmpty && !seenIds.add(id)) continue;
            if (name.isNotEmpty && !seenNames.add(name)) continue;
            fresh.add(item);
          }
          if (fresh.isNotEmpty) {
            _districts
              ..clear()
              ..addAll(fresh);
            _saveToStorage();
            notifyListeners();
          }
        }
      } catch (e) {
        debugPrint('Sync public districts for Sub-Admin error: $e');
      }
      return;
    }
    try {
      final list = await ApiService().fetchAdminDistricts();
      if (list.isNotEmpty) {
        final seenIds = <String>{};
        final seenNames = <String>{};
        final fresh = <Map<String, dynamic>>[];
        for (final raw in list) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final id = (item['id'] ?? '').toString().trim();
          final name = (item['name'] ?? item['district_name'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          if (id.isNotEmpty && !seenIds.add(id)) continue;
          if (name.isNotEmpty && !seenNames.add(name)) continue;
          fresh.add(item);
        }
        _districts
          ..clear()
          ..addAll(fresh);
        _saveToStorage();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync districts error: $e');
    }
  }

  Future<void> syncCurrentSubAdminDistrictsFromApi() async {
    if (_subAdminId.isEmpty) return;
    try {
      final list = await ApiService().fetchSubAdminDistricts(_subAdminId);
      if (list.isNotEmpty) {
        _subAdminDistricts.clear();
        for (final item in list) {
          _subAdminDistricts.add(Map<String, dynamic>.from(item));
        }
        _saveToStorage();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync current subadmin districts error: $e');
    }
  }

  Future<void> syncAssignmentStatsFromApi() async {
    try {
      final stats = await ApiService().fetchAssignmentStatistics();
      if (stats.isNotEmpty) {
        _assignmentStats = Map<String, dynamic>.from(stats);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync assignment stats error: $e');
    }
  }

  Future<void> syncAssignmentHistoryFromApi({
    String? patientId,
    String? dentistId,
    String? districtId,
    String? assignedBy,
    String? assignmentSource,
    String? status,
  }) async {
    try {
      final res = await ApiService().fetchAssignmentHistory(
        patientId: patientId,
        dentistId: dentistId,
        districtId: districtId,
        assignedBy: assignedBy,
        assignmentSource: assignmentSource,
        status: status,
      );
      if (res['success'] == true && res['history'] is List) {
        final seenIds = <String>{};
        final fresh = <Map<String, dynamic>>[];
        for (final raw in res['history']) {
          if (raw is! Map) continue;
          final item = Map<String, dynamic>.from(raw);
          final id = (item['id'] ?? '').toString().trim();
          if (id.isNotEmpty && !seenIds.add(id)) continue;
          fresh.add(item);
        }
        _assignmentHistory
          ..clear()
          ..addAll(fresh);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync assignment history error: $e');
    }
  }

  Future<void> syncDistrictReportsFromApi() async {
    try {
      final list = await ApiService().fetchDistrictReports();
      if (list.isNotEmpty) {
        _districtReports.clear();
        for (final item in list) {
          _districtReports.add(Map<String, dynamic>.from(item));
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync district reports error: $e');
    }
  }

  Future<void> syncSpecialtyAnalyticsFromApi() async {
    try {
      final list = await ApiService().fetchSpecialtyAnalytics();
      if (list.isNotEmpty) {
        _specialtyAnalyticsReport.clear();
        for (final item in list) {
          if (item is Map) {
            _specialtyAnalyticsReport.add(Map<String, dynamic>.from(item));
          }
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Sync specialty analytics error: $e');
    }
  }

  Future<bool> registerSubAdmin({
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
  }) async {
    try {
      final res = await ApiService().createSubAdmin(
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
      );
      if (res['success'] == true) {
        await syncSubAdminsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('registerSubAdmin error: $e');
    }
    return false;
  }

  Future<bool> updateSubAdminDetails({
    required String id,
    String? name,
    String? phone,
    String? password,
    String? status,
    List<String>? permissions,
    List<String>? districtIds,
  }) async {
    try {
      final res = await ApiService().updateSubAdmin(
        id: id,
        name: name,
        phone: phone,
        password: password,
        status: status,
        permissions: permissions,
        districtIds: districtIds,
      );
      if (res['success'] == true) {
        await syncSubAdminsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('updateSubAdminDetails error: $e');
    }
    return false;
  }

  Future<bool> assignSubAdminDistricts(
      String subAdminId, List<String> districtIds) async {
    try {
      final res =
          await ApiService().assignSubAdminDistricts(subAdminId, districtIds);
      if (res['success'] == true) {
        await syncSubAdminsFromApi();
        await syncDistrictsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('assignSubAdminDistricts error: $e');
    }
    return false;
  }

  Future<bool> removeSubAdminDistrict(
      String subAdminId, String districtId) async {
    try {
      final ok =
          await ApiService().removeSubAdminDistrict(subAdminId, districtId);
      if (ok) {
        await syncSubAdminsFromApi();
        await syncDistrictsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('removeSubAdminDistrict error: $e');
    }
    return false;
  }

  Future<bool> updateSubAdminPermissions(
      String subAdminId, List<String> permissions) async {
    try {
      final res =
          await ApiService().updateSubAdminPermissions(subAdminId, permissions);
      if (res['success'] == true) {
        await syncSubAdminsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('updateSubAdminPermissions error: $e');
    }
    return false;
  }

  Future<bool> createDistrict({
    required String name,
    required String state,
    String? code,
    bool isActive = true,
  }) async {
    try {
      final res = await ApiService().createDistrict(
        name: name,
        state: state,
        code: code,
        isActive: isActive,
      );
      if (res['success'] == true) {
        await syncDistrictsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('createDistrict error: $e');
    }
    return false;
  }

  Future<bool> updateDistrict({
    required String id,
    required String name,
    required String state,
    String? code,
    bool? isActive,
  }) async {
    try {
      final res = await ApiService().updateDistrict(
        id: id,
        name: name,
        state: state,
        code: code,
        isActive: isActive,
      );
      if (res['success'] == true) {
        await syncDistrictsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('updateDistrict error: $e');
    }
    return false;
  }

  Future<bool> toggleDistrictStatus(String id, bool isActive) async {
    try {
      final ok = await ApiService().toggleDistrictStatus(id, isActive);
      if (ok) {
        await syncDistrictsFromApi();
        return true;
      }
    } catch (e) {
      debugPrint('toggleDistrictStatus error: $e');
    }
    return false;
  }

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
      final res = await ApiService().assignPatientToDoctor(
        patientId: patientId,
        dentistId: dentistId,
        clinicId: clinicId,
        districtId: districtId,
        reason: reason,
        notes: notes,
        scheduledDate: scheduledDate,
        timeSlot: timeSlot,
      );
      if (res['success'] == true) {
        await syncAssignmentHistoryFromApi();
        await syncAssignmentStatsFromApi();
        await syncAllDataFromApi();
      }
      return res;
    } catch (e) {
      debugPrint('assignPatientToDoctor error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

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
    try {
      final res = await ApiService().reassignPatient(
        patientId: patientId,
        newDentistId: newDentistId,
        requestId: requestId,
        previousAssignmentId: previousAssignmentId,
        reason: reason,
        notes: notes,
        confirmUnavailable: confirmUnavailable,
        expectedUpdatedAt: expectedUpdatedAt,
      );
      if (res['success'] == true) {
        await Future.wait([
          syncProblemRequestsFromApi(),
          syncAssignmentHistoryFromApi(),
          syncAssignmentStatsFromApi(),
          syncNotificationsFromApi(),
        ]);
      }
      return res;
    } catch (e) {
      debugPrint('reassignPatient error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  /// Main Admin: Safely deactivate (or purge when no clinical history exists) a patient account.
  Future<Map<String, dynamic>> deleteAdminPatient(String patientId) async {
    final res = await ApiService().deleteAdminPatient(patientId);
    if (res['success'] == true) {
      await syncPatientsFromApi();
      notifyListeners();
    }
    return res;
  }

  /// Main Admin: Activate, Deactivate, or Suspend a Doctor account without bypassing verification.
  Future<Map<String, dynamic>> updateAdminDoctorStatus(
    String doctorId, {
    required String status,
    String? reason,
  }) async {
    final res = await ApiService().updateAdminDoctorStatus(
      doctorId,
      status: status,
      reason: reason,
    );
    if (res['success'] == true) {
      await syncDoctorsFromApi(adminView: true, forceRefresh: true);
      notifyListeners();
    }
    return res;
  }

  void updateSubAdminStatusLocally(String id, String status) {
    final idx = _subAdmins.indexWhere((s) => (s['id'] ?? '').toString() == id);
    if (idx != -1) {
      final norm = status.trim().toUpperCase();
      _subAdmins[idx]['status'] =
          (norm == 'DEACTIVATED' || norm == 'DISABLED') ? 'INACTIVE' : norm;
      notifyListeners();
    }
  }

  void removeSubAdminLocally(String id) {
    _subAdmins.removeWhere((s) => (s['id'] ?? '').toString() == id);
    notifyListeners();
  }

  Future<void> clearAllDataAndStorage() async {
    _requests.clear();
    _dentistAssignedRequests.clear();
    _syncedAppointmentIds.clear();
    _syncedProblemRequestIds.clear();
    _hasSyncedDoctorActivity = false;
    _isSyncingDoctorActivity = false;
    _doctorActivitySyncError = null;
    _isSyncingMyReferrals = false;
    _hasSyncedMyReferrals = false;
    _myReferralsSyncError = null;
    _medicalRecords.clear();
    _doctorSharedRecords.clear();
    _clinicSharedRecords.clear();
    _allPatients.clear();
    _doctorOwnedPatients.clear();
    _doctorOwnedPatientsOwnerId = '';
    _doctorFavouriteDoctors.clear();
    _doctorFavouriteDoctorIds.clear();
    _doctorFavouriteDoctorsOwnerId = '';
    _doctorFavouriteClinicIds.clear();
    _doctorFavouriteClinicsOwnerId = '';
    _doctorFavouriteClinicsError = null;
    _lastDoctorFavouriteClinicActionError = null;
    _clinicFavouriteDoctors.clear();
    _clinicFavouriteDoctorIds.clear();
    _clinicFavouriteDoctorsOwnerId = '';
    _clinicFavouriteDoctorsError = null;
    _lastClinicFavouriteDoctorActionError = null;
    _clinicFavouriteClinicIds.clear();
    _clinicFavouriteClinicsOwnerId = '';
    _clinicFavouriteClinicsError = null;
    _lastClinicFavouriteClinicActionError = null;
    _myCreatedPatientReferrals.clear();
    _doctorReceivedPatientReferrals.clear();
    _receivedForMePatientReferrals.clear();
    _clinicPatientReferrals.clear();
    _clinicReferralsOwnerId = '';
    _clinicReferralsOwnerName = '';
    _adminPatientReferrals.clear();
    _allDoctors.clear();
    _myDoctorIds.clear();
    _myDoctorsOwnerPatientId = '';
    _myDoctorsMutationEpoch++;
    _myClinicIds.clear();
    _myClinicsOwnerPatientId = '';
    _myClinicsMutationEpoch++;
    _allClinics.clear();
    _appNotifications.clear();
    _districts.clear();
    _subAdminDistricts.clear();
    _assignmentHistory.clear();
    _districtReports.clear();
    _assignmentStats.clear();
    currentPatient = PatientProfile();
    _userPhotoCache.clear();
    currentDoctor = null;
    _isClinicMode = false;
    _authenticatedClinicId = '';
    _authenticatedClinicName = '';
    _authenticatedClinicLocation = '';
    _authenticatedClinicPhone = '';
    _authenticatedClinicEmail = '';
    _authenticatedClinicIsFeatured = false;
    _authenticatedClinicFeaturedPlan = '';
    _authenticatedClinicCoverUrl = '';
    _authenticatedClinicCoverBytes = null;
    _clinicCoverBytesByKey.clear();
    _clinicCoverUrlByKey.clear();
    _clinicFeaturedByKey.clear();
    _clinicFeaturedPlanByKey.clear();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}

    notifyListeners();
  }

  Future<void> syncPatientsFromApi() async {
    try {
      final list = await ApiService().fetchPatients();
      if (list.isNotEmpty) {
        final seenIds = <String>{};
        final seenEmails = <String>{};
        final seenPhones = <String>{};
        final freshPatients = <PatientProfile>[];
        for (final item in list) {
          if (item is! Map) continue;
          final id = (item['id'] ?? '').toString().trim();
          String name = (item['name'] ?? '').toString().trim();
          final email = (item['email'] ?? '').toString().trim();
          final phone = (item['phone'] ?? '').toString().trim();
          final role = (item['role'] ?? '').toString().trim().toLowerCase();

          final isNonPatient =
              (role.contains('admin') && !email.contains('patient')) ||
                  role == 'dentist' ||
                  role == 'doctor' ||
                  role == 'clinic';
          if (isNonPatient) {
            continue;
          }

          final emailLower = email.toLowerCase();
          final phoneDigits = phone.replaceAll(RegExp(r'\D'), '');
          final phone10 = phoneDigits.length >= 10
              ? phoneDigits.substring(phoneDigits.length - 10)
              : phoneDigits;
          if (id.isNotEmpty && !seenIds.add(id)) continue;
          if (emailLower.isNotEmpty && !seenEmails.add(emailLower)) continue;
          if (phone10.length >= 10 && !seenPhones.add(phone10)) continue;

          Map<String, dynamic> tokenMeta = {};
          final devToken =
              (item['device_token'] ?? item['biometric_token'] ?? '')
                  .toString()
                  .trim();
          if (devToken.startsWith('{') && devToken.endsWith('}')) {
            try {
              tokenMeta = jsonDecode(devToken);
            } catch (_) {}
          }

          final rawAge =
              (item['age'] ?? item['patient_age'] ?? tokenMeta['age'] ?? '')
                  .toString()
                  .trim();
          final age = (rawAge.isNotEmpty && rawAge != 'null') ? rawAge : '';
          final rawBlood = (item['bloodGroup'] ??
                  item['blood_group'] ??
                  tokenMeta['bloodGroup'] ??
                  tokenMeta['blood_group'] ??
                  '')
              .toString()
              .trim();
          final bloodGroup =
              (rawBlood.isNotEmpty && rawBlood != 'null') ? rawBlood : '';
          final rawGender =
              (item['gender'] ?? tokenMeta['gender'] ?? '').toString().trim();
          final gender =
              (rawGender.isNotEmpty && rawGender != 'null') ? rawGender : '';
          final emergencyContact = (item['emergency_contact'] ??
                  item['emergencyContact'] ??
                  tokenMeta['emergencyContact'] ??
                  '')
              .toString()
              .trim();

          final city =
              (item['city'] ?? tokenMeta['city'] ?? item['location_city'] ?? '')
                  .toString();
          final pincode = (item['pincode'] ??
                  tokenMeta['pincode'] ??
                  item['postal_code'] ??
                  '')
              .toString();
          final state = (item['state'] ?? tokenMeta['state'] ?? '').toString();
          final address = (item['address'] ??
                  tokenMeta['address'] ??
                  item['location'] ??
                  '')
              .toString();
          final rawDistrictId = (item['districtId'] ??
                  item['district_id'] ??
                  tokenMeta['districtId'] ??
                  tokenMeta['district_id'] ??
                  '')
              .toString();
          final rawDistrict = (item['district'] ??
                  item['district_name'] ??
                  tokenMeta['district'] ??
                  tokenMeta['district_name'] ??
                  '')
              .toString();
          final resolvedDist = resolvePatientDistrictStrict(
            districtId: rawDistrictId,
            district: rawDistrict,
            city: city,
            state: state,
            pincode: pincode,
          );

          if (name.isEmpty && email.isNotEmpty) {
            name = email.split('@').first;
          }
          if (name.isEmpty) {
            name = 'Patient';
          }

          final userLangs = PatientProfile.parseLanguages(
            item['languages'] ?? tokenMeta['languages'],
            preferredFallback: item['preferredLanguage'] ??
                item['preferred_language'] ??
                tokenMeta['preferredLanguage'] ??
                tokenMeta['preferred_language'],
          );

          final rawPhotoToken = item['profilePhoto'] ??
              item['biometric_token'] ??
              tokenMeta['profilePhoto'];
          final parsedPhoto = PatientProfile.parseProfilePhoto(rawPhotoToken);

          final rawCreatedAt =
              (item['created_at'] ?? item['registrationDate'] ?? '')
                  .toString()
                  .trim();
          final rawUpdatedAt = (item['updated_at'] ?? '').toString().trim();
          final rawLatestApptDate =
              (item['latestAppointmentDate'] ?? '').toString().trim();
          final rawLatestActivityAt =
              (item['latestActivityAt'] ?? '').toString().trim();
          final rawTrackingStatus = PatientProfile.cleanString(item['status']);
          final rawAcctStatus = PatientProfile.cleanString(
              item['accountStatus'] ?? item['account_status']);

          final pProfile = PatientProfile(
            id: id,
            name: name,
            email: email,
            phone: phone,
            age: age,
            gender: gender,
            bloodGroup: bloodGroup,
            emergencyContact: emergencyContact,
            city: city,
            pincode: pincode,
            state: resolvedDist.state ?? state,
            districtId: resolvedDist.districtId,
            district: resolvedDist.districtName,
            districtIdentificationStatus: resolvedDist.status,
            address: address,
            languages: userLangs,
            photoBytes: parsedPhoto.bytes,
            profileImageUrl: parsedPhoto.url,
            accountStatus: rawAcctStatus.isNotEmpty ? rawAcctStatus : 'ACTIVE',
            createdAt: rawCreatedAt.isNotEmpty
                ? DateTime.tryParse(rawCreatedAt)
                : null,
            updatedAt: rawUpdatedAt.isNotEmpty
                ? DateTime.tryParse(rawUpdatedAt)
                : null,
            trackingStatus:
                rawTrackingStatus.isNotEmpty ? rawTrackingStatus : 'Registered',
            assignedDoctorId:
                PatientProfile.cleanString(item['assignedDoctorId']).isNotEmpty
                    ? PatientProfile.cleanString(item['assignedDoctorId'])
                    : null,
            assignedDoctorName:
                PatientProfile.cleanString(item['assignedDoctorName'])
                        .isNotEmpty
                    ? PatientProfile.cleanString(item['assignedDoctorName'])
                    : null,
            assignedDoctorSpecialty: PatientProfile.cleanString(
                        item['assignedDoctorSpecialty'])
                    .isNotEmpty
                ? PatientProfile.cleanString(item['assignedDoctorSpecialty'])
                : null,
            latestAppointmentStatus: PatientProfile.cleanString(
                        item['latestAppointmentStatus'])
                    .isNotEmpty
                ? PatientProfile.cleanString(item['latestAppointmentStatus'])
                : null,
            latestAppointmentDate: rawLatestApptDate.isNotEmpty
                ? DateTime.tryParse(rawLatestApptDate)
                : null,
            totalAppointments:
                int.tryParse((item['totalAppointments'] ?? '0').toString()) ??
                    0,
            latestActivityAt: rawLatestActivityAt.isNotEmpty
                ? DateTime.tryParse(rawLatestActivityAt)
                : null,
            latestActivitySummary:
                PatientProfile.cleanString(item['latestActivitySummary'])
                        .isNotEmpty
                    ? PatientProfile.cleanString(item['latestActivitySummary'])
                    : null,
          );
          freshPatients.add(pProfile);

          final authEmail = _safeAuthUserEmail;
          final sess = SessionService().currentSession;
          final sessPhoneDigits =
              (sess?.phone ?? '').replaceAll(RegExp(r'\D'), '');
          final itemPhoneDigits = phone.replaceAll(RegExp(r'\D'), '');
          final sessPhone10 = sessPhoneDigits.length >= 10
              ? sessPhoneDigits.substring(sessPhoneDigits.length - 10)
              : sessPhoneDigits;
          final itemPhone10 = itemPhoneDigits.length >= 10
              ? itemPhoneDigits.substring(itemPhoneDigits.length - 10)
              : itemPhoneDigits;
          final isCurrentPatientMatch = (authEmail != null &&
                  authEmail.isNotEmpty &&
                  authEmail.toLowerCase() == email.toLowerCase()) ||
              (sess != null &&
                  sess.role.toLowerCase() == 'patient' &&
                  sess.userId.isNotEmpty &&
                  sess.userId == id) ||
              (sessPhone10.isNotEmpty &&
                  itemPhone10.isNotEmpty &&
                  sessPhone10 == itemPhone10) ||
              (currentPatient.email.isNotEmpty &&
                  currentPatient.email.toLowerCase() == email.toLowerCase()) ||
              (currentPatient.id.isNotEmpty && currentPatient.id == id);

          if (isCurrentPatientMatch) {
            currentPatient.id = id;
            if (name.isNotEmpty) currentPatient.name = name;
            if (email.isNotEmpty) currentPatient.email = email;
            if (phone.isNotEmpty) currentPatient.phone = phone;
            if (age.isNotEmpty) {
              currentPatient.age = age;
            }
            if (bloodGroup.isNotEmpty &&
                (currentPatient.bloodGroup == 'O Positive (O+)' ||
                    currentPatient.bloodGroup.isEmpty)) {
              currentPatient.bloodGroup = bloodGroup;
            }
            if (gender.isNotEmpty) currentPatient.gender = gender;
            if (emergencyContact.isNotEmpty) {
              currentPatient.emergencyContact = emergencyContact;
            }
            if (city.isNotEmpty) currentPatient.city = city;
            if (pincode.isNotEmpty) currentPatient.pincode = pincode;
            if (state.isNotEmpty) currentPatient.state = state;
            if (address.isNotEmpty) currentPatient.address = address;
            if (userLangs.isNotEmpty) currentPatient.languages = userLangs;
            if (parsedPhoto.bytes != null) {
              currentPatient.photoBytes = parsedPhoto.bytes;
            }
            if (parsedPhoto.url != null) {
              currentPatient.profileImageUrl = parsedPhoto.url;
            }
          }
        }
        _allPatients
          ..clear()
          ..addAll(freshPatients);
      }
      _saveToStorage();
      notifyListeners();
    } catch (e) {
      debugPrint('Sync patients error: $e');
    }
  }

  /// Ensures the active Patient's registration status is verified before
  /// opening any protected feature. Joins any in-flight verification request
  /// so rapid clicks never trigger duplicate API calls or bypass the guard.
  Future<PatientRegistrationStatus> ensurePatientRegistrationVerified({
    bool forceRefresh = false,
  }) async {
    final sess = SessionService().currentSession;
    if (sess == null || sess.role.trim().toLowerCase() != 'patient') {
      return evaluateLocalPatientRegistrationStatus(sessionOverride: sess);
    }

    final expectedUid = sess.canonicalUserId.trim().isNotEmpty
        ? sess.canonicalUserId.trim()
        : sess.userId.trim();

    if (_patientProfileVerifyInFlight != null &&
        _patientProfileVerifyInFlightUserId == expectedUid &&
        !forceRefresh) {
      return _patientProfileVerifyInFlight!;
    }

    if (!forceRefresh &&
        _patientRegistrationUserId == expectedUid &&
        (_patientRegistrationStatus == PatientRegistrationStatus.registered ||
            _patientRegistrationStatus == PatientRegistrationStatus.incomplete)) {
      return _patientRegistrationStatus;
    }

    return syncCurrentPatientProfileFromApi(forceRefresh: forceRefresh);
  }

  /// Syncs the currently authenticated Patient's own profile from backend/Supabase.
  /// Single-flight per user and guarded by a monotonic epoch so out-of-order
  /// responses can never overwrite a newer verified registration state.
  Future<PatientRegistrationStatus> syncCurrentPatientProfileFromApi({
    bool forceRefresh = false,
  }) {
    final sess = SessionService().currentSession;
    if (sess == null || sess.role.trim().toLowerCase() != 'patient') {
      return Future.value(
        evaluateLocalPatientRegistrationStatus(sessionOverride: sess),
      );
    }
    final expectedSessionUid = sess.canonicalUserId.trim().isNotEmpty
        ? sess.canonicalUserId.trim()
        : sess.userId.trim();

    if (_patientProfileVerifyInFlight != null &&
        _patientProfileVerifyInFlightUserId == expectedSessionUid &&
        !forceRefresh) {
      return _patientProfileVerifyInFlight!;
    }

    final myEpoch = ++_patientProfileSyncEpoch;
    final bool wasAlreadyConfirmedRegistered =
        _patientRegistrationUserId == expectedSessionUid &&
            _patientRegistrationStatus == PatientRegistrationStatus.registered;
    final bool wasAlreadyKnownIncomplete =
        _patientRegistrationUserId == expectedSessionUid &&
            _patientRegistrationStatus == PatientRegistrationStatus.incomplete;

    if (!wasAlreadyConfirmedRegistered && !wasAlreadyKnownIncomplete) {
      _patientRegistrationUserId = expectedSessionUid;
      _patientRegistrationStatus = PatientRegistrationStatus.loading;
      _patientRegistrationError = null;
    }

    final future = _runSyncCurrentPatientProfileFromApi(
      sess: sess,
      expectedSessionUid: expectedSessionUid,
      myEpoch: myEpoch,
    );
    _patientProfileVerifyInFlight = future;
    _patientProfileVerifyInFlightUserId = expectedSessionUid;
    future.whenComplete(() {
      if (identical(_patientProfileVerifyInFlight, future)) {
        _patientProfileVerifyInFlight = null;
        _patientProfileVerifyInFlightUserId = '';
      }
    });
    return future;
  }

  Future<PatientRegistrationStatus> _runSyncCurrentPatientProfileFromApi({
    required UserSession sess,
    required String expectedSessionUid,
    required int myEpoch,
  }) async {
    try {
      final detailed = await ApiService()
          .fetchCurrentPatientProfileDetailed(patientId: sess.userId);

      // Discard stale or cross-account responses immediately
      final latestSess = SessionService().currentSession;
      final latestUid = latestSess == null
          ? ''
          : (latestSess.canonicalUserId.trim().isNotEmpty
              ? latestSess.canonicalUserId.trim()
              : latestSess.userId.trim());
      if (myEpoch != _patientProfileSyncEpoch ||
          latestSess == null ||
          latestSess.role.trim().toLowerCase() != 'patient' ||
          latestUid != expectedSessionUid) {
        return _patientRegistrationStatus;
      }

      if (detailed['ok'] != true) {
        final errMsg = detailed['error']?.toString() ??
            'Unable to verify your registration status. Please retry.';
        final bool confirmedExistingRegistered =
            latestSess.metadata['profileCompleted'] == true ||
                hasOwnOperationalPatientHistory(patientId: expectedSessionUid) ||
                (!_looksLikePatientStubProfile(currentPatient,
                        session: latestSess) &&
                    latestSess.metadata['isNewPatient'] != true &&
                    latestSess.metadata['requiresProfileCompletion'] != true &&
                    latestSess.metadata['profileCompleted'] != false);
        _patientRegistrationUserId = expectedSessionUid;
        if (confirmedExistingRegistered) {
          _patientRegistrationStatus = PatientRegistrationStatus.registered;
          _patientRegistrationError = null;
        } else {
          _patientRegistrationStatus = PatientRegistrationStatus.error;
          _patientRegistrationError = errMsg;
        }
        notifyListeners();
        return _patientRegistrationStatus;
      }

      if (detailed['mockNoRemoteData'] == true || detailed['user'] == null) {
        final resolvedLocal = evaluateLocalPatientRegistrationStatus(
          sessionOverride: latestSess,
        );
        _patientRegistrationUserId = expectedSessionUid;
        _patientRegistrationStatus = resolvedLocal;
        _patientRegistrationError = null;
        notifyListeners();
        return resolvedLocal;
      }

      final remoteUser = Map<String, dynamic>.from(detailed['user'] as Map);
      final remoteUid = PatientProfile._cleanString(remoteUser['id']);
      if (remoteUid.isNotEmpty &&
          expectedSessionUid.isNotEmpty &&
          remoteUid != expectedSessionUid) {
        return _patientRegistrationStatus;
      }

      Map<String, dynamic> remoteMeta = const {};
      final rawDeviceToken = remoteUser['device_token'];
      if (rawDeviceToken is Map) {
        remoteMeta = Map<String, dynamic>.from(rawDeviceToken);
      } else if (rawDeviceToken is String &&
          rawDeviceToken.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(rawDeviceToken.trim());
          if (decoded is Map) {
            remoteMeta = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }

      final rawPhotoCandidate = remoteUser['profilePhoto'] ??
          remoteUser['profileImageUrl'] ??
          remoteUser['profile_image_url'] ??
          remoteUser['photoUrl'] ??
          remoteUser['avatar_url'] ??
          remoteUser['photoBase64'] ??
          remoteUser['biometric_token'] ??
          remoteMeta['profilePhoto'] ??
          remoteMeta['profileImageUrl'] ??
          remoteMeta['profile_image_url'] ??
          remoteMeta['avatar_url'] ??
          remoteMeta['photoBase64'];
      final parsedPhoto = PatientProfile.parseProfilePhoto(rawPhotoCandidate);
      final rAge = PatientProfile._cleanString(
          remoteUser['age'] ?? remoteMeta['age']);
      final rGender = PatientProfile._cleanString(
          remoteUser['gender'] ?? remoteMeta['gender']);
      final rPincode = PatientProfile._cleanString(
          remoteUser['pincode'] ?? remoteMeta['pincode']);
      final rCity = PatientProfile._cleanString(
          remoteUser['city'] ?? remoteMeta['city']);
      final rState = PatientProfile._cleanString(
          remoteUser['state'] ?? remoteMeta['state']);
      final rAddress = PatientProfile._cleanString(
          remoteUser['address'] ?? remoteMeta['address']);
      final rDistrict = PatientProfile._cleanString(
          remoteUser['district'] ?? remoteMeta['district']);
      final rDistrictId = PatientProfile._cleanString(
          remoteUser['districtId'] ??
              remoteUser['district_id'] ??
              remoteMeta['districtId']);
      final rBloodGroup = PatientProfile._cleanString(
          remoteUser['bloodGroup'] ??
              remoteUser['blood_group'] ??
              remoteMeta['bloodGroup']);
      final rEmergency = PatientProfile._cleanString(
          remoteUser['emergencyContact'] ??
              remoteUser['emergency_contact'] ??
              remoteMeta['emergencyContact']);
      String rName = PatientProfile._cleanString(remoteUser['name']);
      if (rName.isEmpty || rName.toLowerCase() == 'patient') {
        final metaName = PatientProfile._cleanString(
          remoteMeta['fullName'] ?? remoteMeta['full_name'] ?? remoteMeta['name'],
        );
        if (metaName.isNotEmpty && metaName.toLowerCase() != 'patient') {
          rName = metaName;
        }
      }
      final bool isRealRemoteName = rName.isNotEmpty &&
          rName.toLowerCase() != 'patient' &&
          !rName.toLowerCase().startsWith('user_');
      final rPhone = PatientProfile._cleanString(remoteUser['phone']);
      final rEmail = PatientProfile._cleanString(remoteUser['email']);

      if (remoteUid.isNotEmpty) {
        currentPatient.id = remoteUid;
      }
      if (isRealRemoteName ||
          (rName.isNotEmpty && !currentPatient.hasValidFullName)) {
        currentPatient.name = rName;
      }
      if (rPhone.isNotEmpty) currentPatient.phone = rPhone;
      if (rEmail.isNotEmpty) currentPatient.email = rEmail;
      if (rAge.isNotEmpty) currentPatient.age = rAge;
      if (rGender.isNotEmpty) currentPatient.gender = rGender;
      if (rPincode.isNotEmpty) currentPatient.pincode = rPincode;
      if (rCity.isNotEmpty) currentPatient.city = rCity;
      if (rState.isNotEmpty) currentPatient.state = rState;
      if (rAddress.isNotEmpty) currentPatient.address = rAddress;
      if (rDistrict.isNotEmpty) currentPatient.district = rDistrict;
      if (rDistrictId.isNotEmpty) currentPatient.districtId = rDistrictId;
      if (rBloodGroup.isNotEmpty) currentPatient.bloodGroup = rBloodGroup;
      if (rEmergency.isNotEmpty) currentPatient.emergencyContact = rEmergency;
      if (parsedPhoto.bytes != null) {
        currentPatient.photoBytes = parsedPhoto.bytes;
        currentPatient.profileImageUrl = parsedPhoto.url;
      } else if (parsedPhoto.url != null) {
        currentPatient.photoBytes = null;
        currentPatient.profileImageUrl = parsedPhoto.url;
      } else {
        currentPatient.photoBytes = null;
        currentPatient.profileImageUrl = null;
      }

      final persistedPhotoValue = parsedPhoto.url ??
          (rawPhotoCandidate != null &&
                  PatientProfile._cleanString(rawPhotoCandidate).isNotEmpty
              ? rawPhotoCandidate
              : null);
      final existingSessName = (latestSess.name ?? '').trim();
      final hasRealSessName = existingSessName.isNotEmpty &&
          existingSessName.toLowerCase() != 'patient' &&
          !existingSessName.toLowerCase().startsWith('user_');

      final bool sessionAlreadyCompleted =
          latestSess.metadata['profileCompleted'] == true;
      final bool remoteExplicitlyCompleted =
          remoteUser['isProfileComplete'] == true ||
              remoteUser['profileCompleted'] == true ||
              remoteMeta['profileCompleted'] == true;
      final bool remoteLooksLikeStub =
          _looksLikePatientStubProfile(currentPatient, session: latestSess);
      final bool remoteExplicitlyIncomplete =
          !sessionAlreadyCompleted &&
              !remoteExplicitlyCompleted &&
              (remoteMeta['profileCompleted'] == false ||
                  remoteUser['isProfileComplete'] == false ||
                  remoteLooksLikeStub) &&
              !isRealRemoteName &&
              !currentPatient.isProfileComplete;

      final bool hasOwnHistory =
          hasOwnOperationalPatientHistory(patientId: expectedSessionUid);
      final bool resolvedRegistered = sessionAlreadyCompleted ||
          remoteExplicitlyCompleted ||
          hasOwnHistory ||
          (currentPatient.isProfileComplete &&
              latestSess.metadata['isNewPatient'] != true) ||
          (!remoteLooksLikeStub &&
              latestSess.metadata['isNewPatient'] != true &&
              !remoteExplicitlyIncomplete);

      try {
        await SessionService().updateSessionUser(
          name: isRealRemoteName
              ? rName
              : (!hasRealSessName && currentPatient.hasValidFullName
                  ? currentPatient.name
                  : null),
          phone: rPhone.isNotEmpty ? rPhone : null,
          email: rEmail.isNotEmpty ? rEmail : null,
          additionalMetadata: {
            if (rAge.isNotEmpty) 'age': rAge,
            if (rGender.isNotEmpty) 'gender': rGender,
            if (rPincode.isNotEmpty) 'pincode': rPincode,
            if (rCity.isNotEmpty) 'city': rCity,
            if (rState.isNotEmpty) 'state': rState,
            if (rAddress.isNotEmpty) 'address': rAddress,
            if (rDistrict.isNotEmpty) 'district': rDistrict,
            if (rDistrictId.isNotEmpty) 'districtId': rDistrictId,
            if (rBloodGroup.isNotEmpty) 'bloodGroup': rBloodGroup,
            if (rEmergency.isNotEmpty) 'emergencyContact': rEmergency,
            if (resolvedRegistered) ...{
              'isProfileComplete': true,
              'profileCompleted': true,
              'isNewPatient': false,
              'requiresProfileCompletion': false,
            } else if (remoteExplicitlyIncomplete || remoteLooksLikeStub) ...{
              'profileCompleted': false,
              'requiresProfileCompletion': true,
            },
            if (persistedPhotoValue != null)
              'profilePhoto': persistedPhotoValue,
            if (parsedPhoto.url != null) 'profileImageUrl': parsedPhoto.url,
          },
        );
      } catch (_) {}

      // Re-check epoch after async storage write so stale responses never win
      if (myEpoch != _patientProfileSyncEpoch) {
        return _patientRegistrationStatus;
      }

      _patientRegistrationUserId = expectedSessionUid;
      _patientRegistrationStatus = resolvedRegistered
          ? PatientRegistrationStatus.registered
          : PatientRegistrationStatus.incomplete;
      _patientRegistrationError = null;

      final remotePrefLang = PatientProfile._cleanString(
        remoteUser['preferredLanguage'] ?? remoteUser['preferred_language'],
      );
      final bool hasRemoteLangField = remoteUser.containsKey('languages') ||
          remoteUser.containsKey('preferredLanguage') ||
          remoteUser.containsKey('preferred_language');
      if (hasRemoteLangField) {
        final syncedLangs = PatientProfile.parseLanguages(
          remoteUser['languages'],
          preferredFallback: remotePrefLang,
        );
        currentPatient.languages = syncedLangs;
        try {
          await SessionService().updateSessionUser(
            additionalMetadata: {
              'languages': syncedLangs,
              'preferredLanguage': syncedLangs.join(', '),
            },
          );
        } catch (_) {}
      }
      if (remotePrefLang.isNotEmpty ||
          currentPatient.cleanLanguages.isNotEmpty) {
        await PatientLocaleService().restoreLanguageForPatient(
          patientId: currentPatient.id.trim().isNotEmpty
              ? currentPatient.id.trim()
              : sess.userId,
          serverPreferredLanguage: remotePrefLang.isNotEmpty
              ? remotePrefLang
              : currentPatient.cleanLanguages.join(', '),
          fallbackLanguages: currentPatient.cleanLanguages,
        );
      }

      await _saveToStorage();
      notifyListeners();
      return _patientRegistrationStatus;
    } catch (e) {
      debugPrint('Sync current patient profile notice: $e');
      if (myEpoch == _patientProfileSyncEpoch) {
        final latestSess = SessionService().currentSession;
        final confirmedExisting =
            latestSess?.metadata['profileCompleted'] == true ||
                hasOwnOperationalPatientHistory(patientId: expectedSessionUid);
        _patientRegistrationUserId = expectedSessionUid;
        if (confirmedExisting) {
          _patientRegistrationStatus = PatientRegistrationStatus.registered;
          _patientRegistrationError = null;
        } else {
          _patientRegistrationStatus = PatientRegistrationStatus.error;
          _patientRegistrationError =
              'Unable to verify your registration status. Please try again.';
        }
        notifyListeners();
      }
      return _patientRegistrationStatus;
    }
  }

  Future<void> syncMedicalRecordsFromApi() =>
      _dedupSync('medical_records', _runSyncMedicalRecordsFromApi);

  Future<void> _runSyncMedicalRecordsFromApi() async {
    try {
      final pId = _resolveActivePatientId();
      if (pId.isNotEmpty) {
        final recRes = await _api.fetchMedicalRecordsWithStatus(patientId: pId);
        final apiRecords = List<dynamic>.from(recRes['records'] ?? const []);
        final remoteSucceeded = recRes['success'] == true;
        final apiIds = <String>{};
        final freshMaps = <Map<String, dynamic>>[];
        for (final item in apiRecords) {
          if (item is Map) {
            final itemMap = Map<String, dynamic>.from(item);
            final id = (itemMap['id'] ?? '').toString();
            if (id.isNotEmpty) apiIds.add(id);
            freshMaps.add(itemMap);
          }
        }

        if (remoteSucceeded) {
          _medicalRecords.removeWhere((r) {
            final id = (r['id'] ?? '').toString();
            final rPid =
                (r['patientId'] ?? r['patient_id'] ?? '').toString().trim();
            final belongsToPatient = rPid.isEmpty || rPid == pId;
            return belongsToPatient && id.isNotEmpty && !apiIds.contains(id);
          });
        }

        // Update or insert fresh records from API
        for (final fresh in freshMaps) {
          final id = (fresh['id'] ?? '').toString();
          if (id.isNotEmpty) {
            final existingIdx = _medicalRecords
                .indexWhere((r) => (r['id'] ?? '').toString() == id);
            if (existingIdx != -1) {
              _medicalRecords[existingIdx] = fresh;
            } else {
              _medicalRecords.insert(0, fresh);
            }
          }
        }
        _saveToStorage();
        notifyListeners();
      }

      if (_isDentistMode || currentDoctor != null) {
        await syncDoctorSharedRecordsFromApi();
      }
    } catch (e) {
      debugPrint('Sync medical records error: $e');
    }
  }

  /// Sync patient dental records explicitly shared with the currently logged-in Doctor
  Future<List<Map<String, dynamic>>> syncDoctorSharedRecordsFromApi(
      {String? patientId}) async {
    try {
      final doc = currentDoctor;
      final dId = (doc != null && doc.id.isNotEmpty)
          ? doc.id
          : ((doc != null && doc.userId.isNotEmpty)
              ? doc.userId
              : (_safeAuthUserId ?? ''));
      final dUserId =
          doc?.userId.isNotEmpty == true ? doc!.userId : _safeAuthUserId;
      final dEmail =
          doc?.email.isNotEmpty == true ? doc!.email : _safeAuthUserEmail;

      if (dId.isEmpty && (dEmail == null || dEmail.isEmpty)) {
        return [];
      }

      final sharedList = await ApiService().fetchSharedRecordsForDoctor(
        doctorId: dId.isNotEmpty ? dId : dEmail!,
        doctorUserId: dUserId,
        doctorEmail: dEmail,
        patientId: patientId,
      );

      // Enrich patientName from _allPatients if needed
      for (final rec in sharedList) {
        final recPid = (rec['patientId'] ?? rec['patient_id'] ?? '').toString();
        final curPName = (rec['patientName'] ?? '').toString();
        if ((curPName.isEmpty || curPName == 'Patient') && recPid.isNotEmpty) {
          final matchP = _allPatients.firstWhere(
            (p) => p.id == recPid,
            orElse: () => PatientProfile(),
          );
          if (matchP.name.isNotEmpty) {
            rec['patientName'] = matchP.name;
            rec['patientPhone'] = matchP.phone;
            rec['patientEmail'] = matchP.email;
          }
        }
      }

      if (patientId == null || patientId.trim().isEmpty) {
        _doctorSharedRecords
          ..clear()
          ..addAll(sharedList);
      } else {
        _doctorSharedRecords.removeWhere((r) =>
            (r['patientId'] ?? r['patient_id'] ?? '').toString() ==
            patientId.trim());
        _doctorSharedRecords.insertAll(0, sharedList);
      }
      notifyListeners();
      return List<Map<String, dynamic>>.from(sharedList);
    } catch (e) {
      debugPrint('Sync doctor shared records error: $e');
      return [];
    }
  }

  /// Sync patient health records explicitly shared with the currently logged-in Clinic
  Future<List<Map<String, dynamic>>> syncClinicSharedRecordsFromApi({
    String? clinicId,
    String? patientId,
  }) async {
    try {
      final session = SessionService().currentSession;
      final resolvedClinic = resolveClinic();
      final effectiveClinicId =
          (clinicId ?? resolvedClinic?.id ?? _authenticatedClinicId).trim();
      final effectiveClinicUserId =
          (resolvedClinic?.userId.trim().isNotEmpty == true)
              ? resolvedClinic!.userId.trim()
              : (session?.userId ?? _safeAuthUserId ?? '').trim();
      final effectiveClinicEmail =
          (resolvedClinic?.email.trim().isNotEmpty == true)
              ? resolvedClinic!.email.trim()
              : (session?.email ?? _safeAuthUserEmail ?? '').trim();

      if (effectiveClinicId.isEmpty &&
          effectiveClinicUserId.isEmpty &&
          effectiveClinicEmail.isEmpty) {
        return [];
      }

      final sharedList = await ApiService().fetchSharedRecordsForClinic(
        clinicId: effectiveClinicId.isNotEmpty ? effectiveClinicId : null,
        clinicUserId:
            effectiveClinicUserId.isNotEmpty ? effectiveClinicUserId : null,
        clinicEmail:
            effectiveClinicEmail.isNotEmpty ? effectiveClinicEmail : null,
        patientId: patientId,
      );

      for (final rec in sharedList) {
        final recPid = (rec['patientId'] ?? rec['patient_id'] ?? '').toString();
        final curPName = (rec['patientName'] ?? '').toString();
        if ((curPName.isEmpty || curPName == 'Patient') && recPid.isNotEmpty) {
          final matchP = _allPatients.firstWhere(
            (p) => p.id == recPid,
            orElse: () => PatientProfile(),
          );
          if (matchP.name.isNotEmpty) {
            rec['patientName'] = matchP.name;
            rec['patientPhone'] = matchP.phone;
            rec['patientEmail'] = matchP.email;
          }
        }
      }

      if (patientId == null || patientId.trim().isEmpty) {
        _clinicSharedRecords
          ..clear()
          ..addAll(sharedList);
      } else {
        _clinicSharedRecords.removeWhere((r) =>
            (r['patientId'] ?? r['patient_id'] ?? '').toString() ==
            patientId.trim());
        _clinicSharedRecords.insertAll(0, sharedList);
      }
      notifyListeners();
      return List<Map<String, dynamic>>.from(sharedList);
    } catch (e) {
      debugPrint('Sync clinic shared records error: $e');
      return [];
    }
  }

  bool _isDentistMode = false;
  void setDentistMode(bool enabled) {
    _isDentistMode = enabled;
    if (enabled) {
      if (!_isAdminMode && !_isSubAdminMode) {
        _adminPatientReferrals.clear();
      }
      final allowedIds = _currentDoctorStrictIds();
      if (allowedIds.isNotEmpty) {
        _doctorReceivedPatientReferrals.removeWhere(
          (r) =>
              r.doctorId.trim().isNotEmpty &&
              !allowedIds.contains(r.doctorId.trim()),
        );
      }
      syncProblemRequestsFromApi();
      syncDoctorSharedRecordsFromApi();
    }
  }

  Future<void> syncProblemRequestsFromApi() =>
      _dedupSync('problem_requests', _runSyncProblemRequestsFromApi);

  Future<void> _runSyncProblemRequestsFromApi() async {
    final int seq = ++_problemReqsSyncSeq;
    try {
      final authUser = SupabaseService.safeCurrentUser;
      final activePid = _resolveActivePatientId();
      final String? pId = activePid.isNotEmpty ? activePid : null;
      final pEmail = currentPatient.email.isNotEmpty
          ? currentPatient.email
          : authUser?.email;
      final currentPName = currentPatient.name;

      final isAdmin = _isAdminMode ||
          _isSubAdminMode ||
          (authUser?.email != null &&
              authUser!.email!.toLowerCase().contains('admin')) ||
          currentPatient.email.toLowerCase().contains('admin') ||
          currentPatient.id.toLowerCase().contains('admin');

      final api = ApiService();
      final List problemReqs = isAdmin
          ? await api.fetchAdminProblemRequests()
          : (_isDentistMode
              ? await api.fetchDentistAssignedRequests(
                  dentistId: currentDoctor?.id.isNotEmpty == true
                      ? currentDoctor!.id
                      : currentDoctor?.userId,
                  dentistName: currentDoctor?.name,
                )
              : await api.fetchPatientProblemRequests(patientId: pId));

      final bool authoritativeDentistFetch =
          _isDentistMode && api.lastFetchDentistAssignedRequestsSucceeded;
      final bool authoritativePatientFetch = !isAdmin &&
          !_isDentistMode &&
          api.lastFetchPatientProblemRequestsSucceeded;

      // Discard stale out-of-order response if a newer problem-request sync already started
      if (seq != _problemReqsSyncSeq) return;

      if (problemReqs.isEmpty) {
        if (authoritativeDentistFetch || authoritativePatientFetch) {
          _syncedProblemRequestIds.clear();
        }
        if (authoritativeDentistFetch) {
          // Server confirmed this doctor has 0 active assigned requests (e.g. reassigned away).
          // Remove any stale assigned requests for this doctor from _requests so Doctor A never keeps old cards.
          final serverIds = <String>{};
          _reconcileDoctorRequestsAfterFetch(serverIds);
        } else if (authoritativePatientFetch && pId != null && pId.isNotEmpty) {
          _requests.removeWhere((r) =>
              (r.patientId ?? '').trim() == pId &&
              !_syncedAppointmentIds.contains(r.id) &&
              !(r.problemDescription.startsWith('Scheduled ') &&
                  (r.confirmedTimeSlot?.isNotEmpty ?? false)) &&
              !r.id.startsWith('PR-') &&
              !r.id.startsWith('REQ-'));
          _saveToStorage();
          notifyListeners();
        }
        return;
      }

      final Set<String> fetchedIds = {};

      for (final pr in problemReqs) {
        final prId = (pr['_id'] ?? pr['id'] ?? '').toString();
        if (prId.isEmpty) continue;
        fetchedIds.add(prId.trim());
        final reqPatientId =
            (pr['patient_id'] ?? pr['patientId'] ?? pr['patient']?['id'])
                    ?.toString() ??
                '';

        // ✅ If Dentist mode, enforce strict dentist ownership verification
        if (_isDentistMode) {
          final assignedDocId = (pr['assigned_doctor_id'] ??
                  pr['suggested_dentist_id'] ??
                  pr['dentist']?['id'])
              ?.toString();
          final assignedDocName = (pr['assigned_doctor_name'] ??
                  pr['assignedDoctorName'] ??
                  pr['dentist']?['name'])
              ?.toString();
          final myId = currentDoctor?.id ?? '';
          final myUserId = currentDoctor?.userId ?? '';
          final myEmail = currentDoctor?.email.toLowerCase() ?? '';
          final myName = (currentDoctor?.name ?? '')
              .replaceAll('Dr.', '')
              .replaceAll('Dr. ', '')
              .trim()
              .toLowerCase();

          bool isForMe = false;
          if (myId.isNotEmpty && assignedDocId == myId) isForMe = true;
          if (myUserId.isNotEmpty && assignedDocId == myUserId) isForMe = true;
          if (myEmail.isNotEmpty && assignedDocId?.toLowerCase() == myEmail) {
            isForMe = true;
          }
          if (myName.isNotEmpty &&
              myName != 'dentist' &&
              assignedDocName != null &&
              assignedDocName
                      .replaceAll('Dr.', '')
                      .replaceAll('Dr. ', '')
                      .trim()
                      .toLowerCase() ==
                  myName) {
            isForMe = true;
          }

          if (!isForMe) {
            continue; // Skip records not assigned to this specific doctor!
          }
        }

        // ✅ If NOT admin and NOT dentist, enforce strict patient ownership verification
        if (!isAdmin && !_isDentistMode) {
          final reqPatientEmail = (pr['patient_email'] ??
                      pr['patientEmail'] ??
                      pr['patient']?['email'])
                  ?.toString() ??
              '';
          final reqPatientName = (pr['patient_name'] ??
                      pr['patientName'] ??
                      pr['patient']?['name'])
                  ?.toString() ??
              '';

          bool isMine = false;
          if (pId != null &&
              pId.isNotEmpty &&
              (reqPatientId == pId || reqPatientId.contains(pId))) {
            isMine = true;
          }
          if (pEmail != null &&
              pEmail.isNotEmpty &&
              (reqPatientEmail.toLowerCase() == pEmail.toLowerCase() ||
                  reqPatientId.toLowerCase() == pEmail.toLowerCase())) {
            isMine = true;
          }
          if (currentPName.isNotEmpty &&
              currentPName != 'Patient' &&
              reqPatientName.trim().toLowerCase() ==
                  currentPName.trim().toLowerCase()) {
            isMine = true;
          }

          // Reject records belonging to another patient
          if (!isMine &&
              (pId != null ||
                  pEmail != null ||
                  (currentPName.isNotEmpty && currentPName != 'Patient'))) {
            continue;
          }
        }
        final category = (pr['problem_category'] ??
                pr['problemCategory'] ??
                'Medical Consultation')
            .toString();
        final desc =
            (pr['problem_description'] ?? pr['problemDescription'] ?? '')
                .toString();
        final rawStatus = (pr['status'] ?? 'SUBMITTED').toString();
        final severity = (pr['severity'] ?? 'Moderate').toString();
        final rawAdminNotes =
            pr['admin_notes']?.toString() ?? pr['adminNotes']?.toString();
        String? adminNotes = rawAdminNotes;
        if (rawAdminNotes != null && rawAdminNotes.contains('COORD_META:')) {
          final markerIdx = rawAdminNotes.indexOf('COORD_META:');
          final cleanHuman = rawAdminNotes.substring(0, markerIdx).trim();
          adminNotes = cleanHuman.isNotEmpty ? cleanHuman : null;
        }
        String? confirmedSlot = pr['confirmed_time_slot']?.toString() ??
            pr['confirmedTimeSlot']?.toString();
        final symptoms = (pr['symptoms'] ?? '').toString();
        final preferredLocation =
            (pr['preferred_location'] ?? pr['preferredLocation'] ?? '')
                .toString();
        final patientObj = pr['patient'] is Map ? pr['patient'] : {};
        final dentistObj = pr['dentist'] is Map
            ? pr['dentist']
            : (pr['suggested_dentist'] is Map ? pr['suggested_dentist'] : {});

        final city = (pr['city'] != null && pr['city'].toString().isNotEmpty
                ? pr['city']
                : (patientObj['city'] ?? ''))
            .toString();
        final pincode =
            (pr['pincode'] != null && pr['pincode'].toString().isNotEmpty
                    ? pr['pincode']
                    : (patientObj['pincode'] ?? ''))
                .toString();
        final state = (pr['state'] != null && pr['state'].toString().isNotEmpty
                ? pr['state']
                : (pr['patientState'] ?? patientObj['state'] ?? ''))
            .toString();
        final reqDistrict =
            (pr['district'] != null && pr['district'].toString().isNotEmpty
                    ? pr['district']
                    : (pr['patientDistrict'] ?? patientObj['district'] ?? ''))
                .toString();
        final reqDistrictIdRaw = (pr['district_id'] ??
                pr['districtId'] ??
                pr['patientDistrictId'] ??
                patientObj['district_id'] ??
                patientObj['districtId'] ??
                '')
            .toString()
            .trim();
        final reqDistrictId = reqDistrictIdRaw.isNotEmpty &&
                reqDistrictIdRaw.toLowerCase() != 'null'
            ? reqDistrictIdRaw
            : null;

        final assignedDocId = (pr['assigned_doctor_id'] ??
                pr['suggested_dentist_id'] ??
                dentistObj['id'])
            ?.toString();
        String? assignedDocName = (pr['assigned_doctor_name'] ??
                pr['assignedDoctorName'] ??
                dentistObj['name'])
            ?.toString();
        String? assignedDocSpecialty = (pr['assigned_doctor_specialty'] ??
                pr['assignedDoctorSpecialty'] ??
                dentistObj['speciality'] ??
                dentistObj['specialty'])
            ?.toString();
        String? assignedDocClinic = (pr['assigned_doctor_clinic'] ??
                pr['assignedDoctorClinic'] ??
                dentistObj['clinicName'])
            ?.toString();

        if ((assignedDocName == null ||
                assignedDocName.isEmpty ||
                assignedDocName == 'null' ||
                assignedDocName == 'Dr. Specialist') &&
            dentistObj.isNotEmpty) {
          final dUser = dentistObj['users'] is Map
              ? dentistObj['users']
              : (dentistObj['user'] is Map ? dentistObj['user'] : {});
          final dClinic = dentistObj['clinics'] is Map
              ? dentistObj['clinics']
              : (dentistObj['clinic'] is Map ? dentistObj['clinic'] : {});
          if (dUser['name'] != null && dUser['name'].toString().isNotEmpty) {
            final dn = dUser['name'].toString().trim();
            assignedDocName = dn.startsWith('Dr.') ? dn : 'Dr. $dn';
          }
          if (dentistObj['speciality'] != null &&
              dentistObj['speciality'].toString().isNotEmpty) {
            assignedDocSpecialty = dentistObj['speciality'].toString().trim();
          }
          if (dClinic['clinic_name'] != null &&
              dClinic['clinic_name'].toString().isNotEmpty) {
            assignedDocClinic = dClinic['clinic_name'].toString().trim();
          }
        }

        if (assignedDocName == null ||
            assignedDocName.isEmpty ||
            assignedDocName == 'null' ||
            assignedDocName == 'Dr. Specialist') {
          if (assignedDocId != null && assignedDocId.isNotEmpty) {
            final matchedDoc = _allDoctors.firstWhere(
              (d) =>
                  d.id == assignedDocId ||
                  d.email == assignedDocId ||
                  (d.name.isNotEmpty &&
                      (assignedDocId == d.name ||
                          assignedDocId
                              .contains(d.name.replaceAll('Dr. ', '').trim()))),
              orElse: () => DoctorModel(
                  id: '',
                  name: '',
                  specialty: '',
                  qualification: '',
                  experienceYears: 0,
                  rating: 0,
                  reviewCount: 0,
                  clinicName: '',
                  phone: '',
                  email: '',
                  status: '',
                  nextAvailableSlots: [],
                  consultationFee: ''),
            );
            if (matchedDoc.name.isNotEmpty) {
              assignedDocName = matchedDoc.name;
              assignedDocSpecialty = matchedDoc.specialty;
              assignedDocClinic = matchedDoc.clinicName;
            }
          }
        }

        if (assignedDocName == null || assignedDocName == 'null') {
          assignedDocName = '';
        }

        // Normalize status from DB to frontend display values
        final rawStatusUpper = rawStatus.toUpperCase();
        String normalizedStatus;
        if (rawStatusUpper == 'CONFIRMED' ||
            rawStatusUpper == 'ACCEPTED' ||
            rawStatusUpper == 'DENTIST_ACCEPTED') {
          normalizedStatus = 'Confirmed';
        } else if (rawStatusUpper == 'DENTIST_ASSIGNED' ||
            rawStatusUpper == 'DENTIST_SUGGESTED' ||
            rawStatusUpper == 'PENDING_DENTIST_CONFIRMATION' ||
            (assignedDocName.isNotEmpty)) {
          normalizedStatus = 'Doctor Assigned';
        } else if (rawStatusUpper == 'ADMIN_REVIEWED' ||
            rawStatusUpper == 'ADMIN_REVIEW') {
          normalizedStatus = 'Admin Review';
        } else {
          normalizedStatus =
              'Submitted'; // SUBMITTED / PENDING_ADMIN_REVIEW / anything else
        }

        String pName = '';
        for (final candidate in [
          patientObj['name'],
          pr['patientName'],
          pr['patient_name'],
        ]) {
          final s = (candidate ?? '').toString().trim();
          final lower = s.toLowerCase();
          if (s.isNotEmpty &&
              lower != 'patient' &&
              lower != 'patient consultation' &&
              lower != 'null' &&
              !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
            pName = s;
            break;
          }
        }
        String pPhone = (pr['patientPhone'] ??
                pr['patient_phone'] ??
                patientObj['phone'] ??
                '')
            .toString()
            .trim();

        if (pName.isEmpty || pName.toLowerCase() == 'patient') {
          if (reqPatientId.isNotEmpty) {
            final matchById = _allPatients.firstWhere(
              (p) => p.id == reqPatientId,
              orElse: () => PatientProfile(name: ''),
            );
            if (matchById.name.isNotEmpty &&
                matchById.name.toLowerCase() != 'patient') {
              pName = matchById.name;
              if (pPhone.isEmpty) pPhone = matchById.phone;
            }
          }
        }

        if (pName.isEmpty || pName.toLowerCase() == 'patient') {
          final matchingPatient = reqPatientId.isNotEmpty
              ? _allPatients
                  .where((p) => p.id == reqPatientId && p.name.isNotEmpty)
                  .firstOrNull
              : null;
          pName = matchingPatient != null && matchingPatient.name.isNotEmpty
              ? matchingPatient.name
              : 'Patient';
          if (pPhone.isEmpty && matchingPatient != null) {
            pPhone = matchingPatient.phone;
          }
        }

        final parsedPrLangs = PatientProfile.parseLanguages(
          pr['patientLanguages'] ??
              pr['patient_languages'] ??
              patientObj['languages'],
          preferredFallback: pr['patientPreferredLanguage'] ??
              pr['patient_preferred_language'] ??
              patientObj['preferredLanguage'] ??
              patientObj['preferred_language'],
        );

        final newReq = PatientConsultationRequest(
          id: prId,
          patientId: reqPatientId.isNotEmpty ? reqPatientId : pId,
          patientName: pName,
          patientPhone: pPhone,
          patientLanguages: parsedPrLangs,
          problemCategory: category,
          problemDescription: desc,
          symptoms: symptoms,
          preferredLocation: preferredLocation,
          severity: severity,
          submittedAt: pr['created_at'] != null
              ? DateTime.tryParse(pr['created_at'].toString()) ?? DateTime.now()
              : DateTime.now(),
          status: normalizedStatus,
          adminNotes: adminNotes,
          assignedDoctorId: assignedDocId,
          assignedDoctorName: assignedDocName,
          assignedDoctorSpecialty: assignedDocSpecialty,
          assignedDoctorClinic: assignedDocClinic,
          confirmedTimeSlot: confirmedSlot,
          city: city,
          pincode: pincode,
          state: state,
          district: reqDistrict,
          districtId: reqDistrictId,
        );

        final existingIdx = _requests.indexWhere((r) {
          if (r.id == prId) return true;
          final rIsDraft = r.id.startsWith('PR-') || r.id.startsWith('REQ-');
          if (!rIsDraft) return false;
          if (reqPatientId.isNotEmpty &&
              r.patientId == reqPatientId &&
              r.problemCategory.trim().toLowerCase() ==
                  category.trim().toLowerCase()) {
            return true;
          }
          if (pName.isNotEmpty &&
              pName.toLowerCase() != 'patient' &&
              r.patientName.trim().toLowerCase() ==
                  pName.trim().toLowerCase() &&
              r.problemCategory.trim().toLowerCase() ==
                  category.trim().toLowerCase()) {
            return true;
          }
          return false;
        });

        if (existingIdx != -1) {
          final existing = _requests[existingIdx];
          final existingDocId = (existing.assignedDoctorId ?? '').trim();
          final nextDocId = (assignedDocId ?? '').trim();
          final doctorReassignedOrCleared = (nextDocId.isNotEmpty &&
                  existingDocId.isNotEmpty &&
                  nextDocId != existingDocId) ||
              (nextDocId.isEmpty && existingDocId.isNotEmpty) ||
              (normalizedStatus == 'Submitted' ||
                  normalizedStatus == 'Admin Review');

          if (!doctorReassignedOrCleared &&
              (existing.status == 'Confirmed' ||
                  existing.status == 'Accepted')) {
            if (normalizedStatus != 'Confirmed' &&
                normalizedStatus != 'Accepted') {
              normalizedStatus = 'Confirmed';
            }
            if ((confirmedSlot == null || confirmedSlot.isEmpty) &&
                existing.confirmedTimeSlot != null) {
              confirmedSlot = existing.confirmedTimeSlot;
            }
          }
          _requests[existingIdx] = PatientConsultationRequest(
            id: prId,
            patientId:
                reqPatientId.isNotEmpty ? reqPatientId : existing.patientId,
            patientName: pName,
            patientPhone: pPhone,
            patientLanguages: parsedPrLangs.isNotEmpty
                ? parsedPrLangs
                : existing.patientLanguages,
            problemCategory: category,
            problemDescription: desc,
            symptoms: symptoms,
            preferredLocation: preferredLocation,
            severity: severity,
            submittedAt: pr['created_at'] != null
                ? DateTime.tryParse(pr['created_at'].toString()) ??
                    DateTime.now()
                : existing.submittedAt,
            status: normalizedStatus,
            adminNotes: (adminNotes != null && adminNotes.isNotEmpty)
                ? adminNotes
                : existing.adminNotes,
            assignedDoctorId: doctorReassignedOrCleared
                ? (nextDocId.isNotEmpty ? nextDocId : null)
                : (nextDocId.isNotEmpty
                    ? nextDocId
                    : existing.assignedDoctorId),
            assignedDoctorName: doctorReassignedOrCleared
                ? (assignedDocName.isNotEmpty && assignedDocName != 'null'
                    ? assignedDocName
                    : null)
                : ((assignedDocName.isNotEmpty && assignedDocName != 'null')
                    ? assignedDocName
                    : existing.assignedDoctorName),
            assignedDoctorSpecialty: doctorReassignedOrCleared
                ? assignedDocSpecialty
                : ((assignedDocSpecialty != null &&
                        assignedDocSpecialty.isNotEmpty)
                    ? assignedDocSpecialty
                    : existing.assignedDoctorSpecialty),
            assignedDoctorClinic: doctorReassignedOrCleared
                ? assignedDocClinic
                : ((assignedDocClinic != null && assignedDocClinic.isNotEmpty)
                    ? assignedDocClinic
                    : existing.assignedDoctorClinic),
            confirmedTimeSlot: doctorReassignedOrCleared
                ? confirmedSlot
                : ((confirmedSlot != null && confirmedSlot.isNotEmpty)
                    ? confirmedSlot
                    : existing.confirmedTimeSlot),
            city: city.isNotEmpty ? city : existing.city,
            pincode: pincode.isNotEmpty ? pincode : existing.pincode,
            state: state.isNotEmpty ? state : existing.state,
            district: reqDistrict.isNotEmpty ? reqDistrict : existing.district,
            districtId: reqDistrictId ?? existing.districtId,
          );
        } else {
          _requests.add(newReq);
        }
      }

      _syncedProblemRequestIds
        ..clear()
        ..addAll(fetchedIds);

      if (authoritativeDentistFetch) {
        _reconcileDoctorRequestsAfterFetch(fetchedIds, saveAndNotify: false);
      }

      // Final deduplication pass keyed by authoritative UUID so distinct requests never collapse together
      final Map<String, PatientConsultationRequest> deduplicated = {};
      for (final r in _requests) {
        final hasRealUuid = r.id.isNotEmpty &&
            !r.id.startsWith('PR-') &&
            !r.id.startsWith('REQ-');
        final pKey = (r.patientId != null &&
                r.patientId!.isNotEmpty &&
                !r.patientId!.startsWith('USR-'))
            ? r.patientId!.trim().toLowerCase()
            : (r.patientName.isNotEmpty &&
                    r.patientName.toLowerCase() != 'patient' &&
                    r.patientName != 'Patient Consultation'
                ? r.patientName.trim().toLowerCase()
                : '');
        final catKey = r.problemCategory.trim().toLowerCase();
        final key = hasRealUuid
            ? r.id.trim()
            : ((pKey.isNotEmpty && catKey.isNotEmpty)
                ? '${pKey}_$catKey'
                : r.id);

        if (!deduplicated.containsKey(key)) {
          deduplicated[key] = r;
        } else {
          final existing = deduplicated[key]!;
          final hasAssignedDoctor = (r.assignedDoctorName != null &&
              r.assignedDoctorName!.isNotEmpty &&
              r.assignedDoctorName != 'null');
          final isConfirmed = (r.status == 'Confirmed' ||
              r.status == 'Accepted' ||
              r.status == 'Doctor Assigned');

          deduplicated[key] = PatientConsultationRequest(
            id: hasRealUuid ? r.id : existing.id,
            patientId: (r.patientId != null && r.patientId!.isNotEmpty)
                ? r.patientId
                : existing.patientId,
            patientName: (r.patientName.isNotEmpty &&
                    r.patientName != 'Patient' &&
                    r.patientName != 'Patient Consultation')
                ? r.patientName
                : existing.patientName,
            patientPhone: r.patientPhone.isNotEmpty
                ? r.patientPhone
                : existing.patientPhone,
            patientLanguages: r.patientLanguages.isNotEmpty
                ? r.patientLanguages
                : existing.patientLanguages,
            problemCategory: r.problemCategory.isNotEmpty
                ? r.problemCategory
                : existing.problemCategory,
            problemDescription: (r.problemDescription.isNotEmpty &&
                    r.problemDescription != 'Scheduled dental consultation' &&
                    r.problemDescription != 'Scheduled medical consultation')
                ? r.problemDescription
                : existing.problemDescription,
            symptoms: r.symptoms.isNotEmpty ? r.symptoms : existing.symptoms,
            preferredLocation: r.preferredLocation.isNotEmpty
                ? r.preferredLocation
                : existing.preferredLocation,
            severity: r.severity.isNotEmpty ? r.severity : existing.severity,
            submittedAt: r.submittedAt,
            status: (isConfirmed || r.status.isNotEmpty)
                ? r.status
                : existing.status,
            adminNotes: (r.adminNotes != null && r.adminNotes!.isNotEmpty)
                ? r.adminNotes
                : existing.adminNotes,
            assignedDoctorId:
                (r.assignedDoctorId != null && r.assignedDoctorId!.isNotEmpty)
                    ? r.assignedDoctorId
                    : existing.assignedDoctorId,
            assignedDoctorName: hasAssignedDoctor
                ? r.assignedDoctorName
                : existing.assignedDoctorName,
            assignedDoctorSpecialty: (r.assignedDoctorSpecialty != null &&
                    r.assignedDoctorSpecialty!.isNotEmpty)
                ? r.assignedDoctorSpecialty
                : existing.assignedDoctorSpecialty,
            assignedDoctorClinic: (r.assignedDoctorClinic != null &&
                    r.assignedDoctorClinic!.isNotEmpty)
                ? r.assignedDoctorClinic
                : existing.assignedDoctorClinic,
            confirmedTimeSlot:
                (r.confirmedTimeSlot != null && r.confirmedTimeSlot!.isNotEmpty)
                    ? r.confirmedTimeSlot
                    : existing.confirmedTimeSlot,
            city: r.city.isNotEmpty ? r.city : existing.city,
            pincode: r.pincode.isNotEmpty ? r.pincode : existing.pincode,
            state: r.state.isNotEmpty ? r.state : existing.state,
            district: r.district.isNotEmpty ? r.district : existing.district,
            districtId: r.districtId ?? existing.districtId,
          );
        }
      }
      _requests.clear();
      _requests.addAll(deduplicated.values);

      _saveToStorage();
      notifyListeners();
    } catch (e) {
      debugPrint('Sync problem requests error: $e');
    }
  }

  void _reconcileDoctorRequestsAfterFetch(Set<String> authoritativeServerIds,
      {bool saveAndNotify = true}) {
    final docIds = <String>{
      if (currentDoctor != null && currentDoctor!.id.isNotEmpty)
        currentDoctor!.id.trim(),
      if (currentDoctor != null && currentDoctor!.userId.isNotEmpty)
        currentDoctor!.userId.trim(),
      if (currentDoctor != null && currentDoctor!.email.isNotEmpty)
        currentDoctor!.email.trim().toLowerCase(),
    };
    final docNameClean = (currentDoctor?.name ?? '')
        .replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();
    _requests.removeWhere((r) {
      final cleanId = r.id.trim();
      if (cleanId.startsWith('PR-') || cleanId.startsWith('REQ-')) return false;
      // CRITICAL: Never prune appointment records when reconciling patient_problem_requests!
      if (_isAppointmentRecord(r)) return false;
      if (authoritativeServerIds.contains(cleanId)) return false;
      final aId = (r.assignedDoctorId ?? '').trim();
      final aName = (r.assignedDoctorName ?? '')
          .replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
          .trim()
          .toLowerCase();
      final belongsToMe = (aId.isNotEmpty && docIds.contains(aId)) ||
          (docNameClean.isNotEmpty &&
              docNameClean != 'dentist' &&
              aName.isNotEmpty &&
              aName == docNameClean);
      return belongsToMe;
    });
    if (saveAndNotify) {
      _saveToStorage();
      notifyListeners();
    }
  }

  Future<List<Map<String, dynamic>>> fetchPatientAssignmentTimeline(
      [String? patientId]) async {
    final targetId = (patientId != null && patientId.trim().isNotEmpty)
        ? patientId.trim()
        : (currentPatient.id.trim().isNotEmpty
            ? currentPatient.id.trim()
            : (_safeAuthUserId ?? ''));
    if (targetId.isEmpty) return const [];
    try {
      final raw = await ApiService().fetchPatientAssignmentTimeline(targetId);
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (e) {
      debugPrint('Fetch patient timeline notice: $e');
      return const [];
    }
  }

  Future<void> syncDentistAssignedRequestsFromApi([String? dentistId]) async {
    final int seq = ++_dentistAssignedSyncSeq;
    try {
      String targetDocId = '';
      if (dentistId != null && dentistId.trim().isNotEmpty) {
        targetDocId = dentistId.trim();
      } else if (currentDoctor != null) {
        targetDocId = currentDoctor!.id.isNotEmpty
            ? currentDoctor!.id
            : (currentDoctor!.userId.isNotEmpty
                ? currentDoctor!.userId
                : currentDoctor!.email);
      } else if (_safeAuthUserId != null) {
        targetDocId = _safeAuthUserId!;
      }

      if (targetDocId.isEmpty) {
        // Do not wipe cached assigned requests while doctor identity is still hydrating.
        return;
      }

      final api = ApiService();
      final List problemReqs = await api.fetchDentistAssignedRequests(
        dentistId: targetDocId,
        dentistName: currentDoctor?.name,
      );
      if (seq != _dentistAssignedSyncSeq) return;
      final bool authoritativeFetchSucceeded =
          api.lastFetchDentistAssignedRequestsSucceeded;

      final List<PatientConsultationRequest> freshAssigned = [];

      for (final pr in problemReqs) {
        final prId = (pr['_id'] ?? pr['id'] ?? '').toString();
        if (prId.isEmpty) continue;
        final reqPatientId =
            (pr['patient_id'] ?? pr['patientId'] ?? pr['patient']?['id'])
                    ?.toString() ??
                '';
        final category = (pr['problem_category'] ??
                pr['problemCategory'] ??
                'Medical Consultation')
            .toString();
        final desc =
            (pr['problem_description'] ?? pr['problemDescription'] ?? '')
                .toString();
        final rawStatus = (pr['status'] ?? 'SUBMITTED').toString();
        final severity = (pr['severity'] ?? 'Moderate').toString();
        final rawAdminNotes =
            pr['admin_notes']?.toString() ?? pr['adminNotes']?.toString();
        String? adminNotes = rawAdminNotes;
        if (rawAdminNotes != null && rawAdminNotes.contains('COORD_META:')) {
          final markerIdx = rawAdminNotes.indexOf('COORD_META:');
          final cleanHuman = rawAdminNotes.substring(0, markerIdx).trim();
          adminNotes = cleanHuman.isNotEmpty ? cleanHuman : null;
        }
        String? confirmedSlot = pr['confirmed_time_slot']?.toString() ??
            pr['confirmedTimeSlot']?.toString();
        final symptoms = (pr['symptoms'] ?? '').toString();
        final preferredLocation =
            (pr['preferred_location'] ?? pr['preferredLocation'] ?? '')
                .toString();
        final city = (pr['city'] ?? pr['patient']?['city'] ?? '').toString();
        final pincode =
            (pr['pincode'] ?? pr['patient']?['pincode'] ?? '').toString();
        final state = (pr['state'] ?? pr['patient']?['state'] ?? '').toString();

        final assignedDocId = (pr['assigned_doctor_id'] ??
                pr['suggested_dentist_id'] ??
                pr['dentist']?['id'])
            ?.toString();
        String? assignedDocName = (pr['assigned_doctor_name'] ??
                pr['assignedDoctorName'] ??
                pr['dentist']?['name'])
            ?.toString();
        String? assignedDocSpecialty = (pr['assigned_doctor_specialty'] ??
                pr['assignedDoctorSpecialty'] ??
                pr['dentist']?['specialty'])
            ?.toString();
        String? assignedDocClinic = (pr['assigned_doctor_clinic'] ??
                pr['assignedDoctorClinic'] ??
                pr['dentist']?['clinicName'])
            ?.toString();

        if ((assignedDocName == null ||
                assignedDocName.isEmpty ||
                assignedDocName == 'null') &&
            assignedDocId != null &&
            assignedDocId.isNotEmpty) {
          final matchedDoc = _allDoctors.firstWhere(
            (d) =>
                d.id == assignedDocId ||
                (d.userId.isNotEmpty && d.userId == assignedDocId) ||
                d.email == assignedDocId ||
                (d.name.isNotEmpty &&
                    assignedDocId
                        .contains(d.name.replaceAll('Dr. ', '').trim())),
            orElse: () => DoctorModel(
                id: '',
                name: '',
                specialty: '',
                qualification: '',
                experienceYears: 0,
                rating: 0,
                reviewCount: 0,
                clinicName: '',
                phone: '',
                email: '',
                status: '',
                nextAvailableSlots: [],
                consultationFee: ''),
          );
          if (matchedDoc.name.isNotEmpty) {
            assignedDocName = matchedDoc.name;
            assignedDocSpecialty = matchedDoc.specialty;
            assignedDocClinic = matchedDoc.clinicName;
          }
        }

        if (assignedDocName == null || assignedDocName == 'null') {
          assignedDocName = '';
        }

        final rawStatusUpper = rawStatus.toUpperCase();
        String normalizedStatus;
        if (rawStatusUpper == 'CONFIRMED' ||
            rawStatusUpper == 'ACCEPTED' ||
            rawStatusUpper == 'DENTIST_ACCEPTED') {
          normalizedStatus = 'Confirmed';
        } else if (rawStatusUpper == 'DENTIST_ASSIGNED' ||
            rawStatusUpper == 'DENTIST_SUGGESTED' ||
            rawStatusUpper == 'PENDING_DENTIST_CONFIRMATION' ||
            assignedDocName.isNotEmpty) {
          normalizedStatus = 'Doctor Assigned';
        } else if (rawStatusUpper == 'ADMIN_REVIEWED' ||
            rawStatusUpper == 'ADMIN_REVIEW') {
          normalizedStatus = 'Admin Review';
        } else {
          normalizedStatus = 'Submitted';
        }

        // Preserve local confirmed state if already accepted in either collection
        final existingInRequests = _requests
            .where((r) =>
                r.id == prId ||
                (r.id.isNotEmpty &&
                    prId.isNotEmpty &&
                    (r.id.contains(prId) || prId.contains(r.id))))
            .toList();
        final existingInAssigned = _dentistAssignedRequests
            .where((r) =>
                r.id == prId ||
                (r.id.isNotEmpty &&
                    prId.isNotEmpty &&
                    (r.id.contains(prId) || prId.contains(r.id))))
            .toList();
        final isConfirmedLocal = (existingInRequests.isNotEmpty &&
                (existingInRequests.first.status == 'Confirmed' ||
                    existingInRequests.first.status == 'Accepted')) ||
            (existingInAssigned.isNotEmpty &&
                (existingInAssigned.first.status == 'Confirmed' ||
                    existingInAssigned.first.status == 'Accepted'));

        if (isConfirmedLocal) {
          normalizedStatus = 'Confirmed';
          if (confirmedSlot == null || confirmedSlot.isEmpty) {
            confirmedSlot = (existingInRequests.isNotEmpty &&
                    existingInRequests.first.confirmedTimeSlot != null &&
                    existingInRequests.first.confirmedTimeSlot!.isNotEmpty)
                ? existingInRequests.first.confirmedTimeSlot
                : (existingInAssigned.isNotEmpty
                    ? existingInAssigned.first.confirmedTimeSlot
                    : null);
          }
        }

        final patientObj = pr['patient'] ?? {};
        String pName = '';
        for (final candidate in [
          patientObj['name'],
          pr['patientName'],
          pr['patient_name'],
        ]) {
          final s = (candidate ?? '').toString().trim();
          final lower = s.toLowerCase();
          if (s.isNotEmpty &&
              lower != 'patient' &&
              lower != 'patient consultation' &&
              lower != 'null' &&
              !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
            pName = s;
            break;
          }
        }
        String pPhone = (pr['patientPhone'] ??
                pr['patient_phone'] ??
                patientObj['phone'] ??
                '')
            .toString()
            .trim();

        if (pName.isEmpty || pName.toLowerCase() == 'patient') {
          final matchingPatient = reqPatientId.isNotEmpty
              ? _allPatients
                  .where((p) => p.id == reqPatientId && p.name.isNotEmpty)
                  .firstOrNull
              : null;
          pName = matchingPatient != null && matchingPatient.name.isNotEmpty
              ? matchingPatient.name
              : 'Patient';
          if (pPhone.isEmpty && matchingPatient != null) {
            pPhone = matchingPatient.phone;
          }
        }

        final parsedAssignedLangs = PatientProfile.parseLanguages(
          pr['patientLanguages'] ??
              pr['patient_languages'] ??
              (patientObj is Map ? patientObj['languages'] : null),
          preferredFallback: pr['patientPreferredLanguage'] ??
              pr['patient_preferred_language'] ??
              (patientObj is Map
                  ? (patientObj['preferredLanguage'] ??
                      patientObj['preferred_language'])
                  : null),
        );

        freshAssigned.add(
          PatientConsultationRequest(
            id: prId,
            patientId: reqPatientId.isNotEmpty ? reqPatientId : null,
            patientName: pName,
            patientPhone: pPhone,
            patientLanguages: parsedAssignedLangs,
            problemCategory: category,
            problemDescription: desc,
            symptoms: symptoms,
            preferredLocation: preferredLocation,
            severity: severity,
            submittedAt: pr['created_at'] != null
                ? DateTime.tryParse(pr['created_at'].toString()) ??
                    DateTime.now()
                : DateTime.now(),
            status: normalizedStatus,
            adminNotes: adminNotes,
            assignedDoctorId: assignedDocId,
            assignedDoctorName: assignedDocName,
            assignedDoctorSpecialty: assignedDocSpecialty,
            assignedDoctorClinic: assignedDocClinic,
            confirmedTimeSlot: confirmedSlot,
            city: city,
            pincode: pincode,
            state: state,
          ),
        );
      }

      if (!authoritativeFetchSucceeded) {
        // Network/auth failure: NEVER clear existing cached assigned requests!
        final statusCode = api.lastFetchDentistAssignedRequestsStatusCode;
        _isSyncingDoctorActivity = false;
        if (statusCode == 401) {
          _doctorActivitySyncError =
              'Session expired. Please sign in again to refresh activity.';
        } else if (statusCode == 403) {
          _doctorActivitySyncError =
              'Unable to load assigned activity. Please retry.';
        } else if (statusCode != null && statusCode >= 500) {
          _doctorActivitySyncError =
              'Server error while loading activity. Showing cached activity.';
        } else {
          _doctorActivitySyncError =
              'Unable to reach server. Showing cached activity.';
        }
        notifyListeners();
        return;
      } else {
        // Authoritative backend queue fetched: clear any previous error banner and reconcile reassigned problem requests
        final freshIds = freshAssigned
            .map((r) => r.id.trim())
            .where((id) => id.isNotEmpty)
            .toSet();
        _syncedProblemRequestIds
          ..clear()
          ..addAll(freshIds);
        _reconcileDoctorRequestsAfterFetch(freshIds, saveAndNotify: false);
        _isSyncingDoctorActivity = false;
        _doctorActivitySyncError = null;
        _hasSyncedDoctorActivity = true;
      }

      _dentistAssignedRequests.clear();
      _dentistAssignedRequests.addAll(freshAssigned);
      _saveToStorage();
      notifyListeners();
    } catch (e) {
      debugPrint('Sync dentist assigned requests error: $e');
    }
  }

  Future<void> syncClinicsFromApi() =>
      _dedupSync('clinics', _runSyncClinicsFromApi);

  Future<void> _runSyncClinicsFromApi() async {
    try {
      final api = ApiService();
      final list = await api.fetchClinics();
      if (list.isEmpty && !api.lastFetchClinicsSucceeded) {
        return;
      }
      final seenIds = <String>{};
      final seenNames = <String>{};
      final freshClinics = <ClinicModel>[];
      for (final item in list) {
        if (item is! Map) continue;
        final model = ClinicModel.fromJson(Map<String, dynamic>.from(item));
        final idKey = model.id.trim();
        final nameLocKey =
            '${model.clinicName.trim().toLowerCase()}|${model.location.trim().toLowerCase()}';
        if (idKey.isNotEmpty && !seenIds.add(idKey)) continue;
        if (model.clinicName.trim().isNotEmpty && !seenNames.add(nameLocKey)) {
          continue;
        }
        freshClinics.add(model);
      }
      _allClinics
        ..clear()
        ..addAll(freshClinics);
      // Hydrate cross-device saved cover URLs from backend into clinic lookup maps & active clinic session
      for (final c in freshClinics) {
        final cCover = c.coverImageUrl.trim();
        final idKey = c.id.trim().toLowerCase();
        final nameKey = c.clinicName.trim().toLowerCase();
        if (cCover.isNotEmpty) {
          if (idKey.isNotEmpty) _clinicCoverUrlByKey[idKey] = cCover;
          if (nameKey.isNotEmpty) _clinicCoverUrlByKey[nameKey] = cCover;
        }
        final matchesAuthClinic = (_authenticatedClinicId.trim().isNotEmpty &&
                c.id.trim() == _authenticatedClinicId.trim()) ||
            (_authenticatedClinicName.trim().isNotEmpty &&
                c.clinicName.trim().toLowerCase() ==
                    _authenticatedClinicName.trim().toLowerCase());
        if (matchesAuthClinic && cCover.isNotEmpty) {
          _authenticatedClinicCoverUrl = cCover;
        }
      }
      _saveToStorage();
      notifyListeners();
    } catch (e) {
      debugPrint('Sync clinics error: $e');
    }
  }

  /// Return doctors belonging strictly to a specific clinic (matches clinicId first, then exact clinicName).
  List<DoctorModel> getDoctorsForClinic(ClinicModel clinic, {bool onlyEligible = false}) {
    final cId = clinic.id.trim();
    final cUserId = clinic.userId.trim();
    final cName = clinic.clinicName.trim().toLowerCase();
    const genericPlaceholders = {
      '',
      'independent practice',
      'gs health partner clinic',
      'gs health medical center',
      'gs health practice',
      'gs health care clinic',
    };
    final seenIds = <String>{};
    return _allDoctors.where((d) {
      if (onlyEligible && (!d.isPubliclyEligible || !d.isAvailable)) {
        return false;
      }
      bool matches = false;
      final dClinicId = d.clinicId.trim();
      if (dClinicId.isNotEmpty &&
          (dClinicId == cId || (cUserId.isNotEmpty && dClinicId == cUserId))) {
        matches = true;
      }
      if (!matches) {
        for (final ac in d.associatedClinics) {
          final acId = (ac['clinicId'] ?? ac['clinic_id'] ?? ac['id'] ?? '').trim();
          final acName = (ac['clinicName'] ?? ac['clinic_name'] ?? '').trim().toLowerCase();
          if (acId.isNotEmpty &&
              (acId == cId || (cUserId.isNotEmpty && acId == cUserId))) {
            matches = true;
            break;
          }
          if (cName.isNotEmpty &&
              !genericPlaceholders.contains(acName) &&
              acName == cName) {
            matches = true;
            break;
          }
        }
      }
      if (!matches) {
        final dCName = d.clinicName.trim().toLowerCase();
        if (cName.isNotEmpty &&
            !genericPlaceholders.contains(dCName) &&
            dCName == cName) {
          matches = true;
        }
      }
      if (!matches) return false;
      final dedupKey = d.id.trim().isNotEmpty ? d.id.trim() : d.userId.trim();
      if (dedupKey.isNotEmpty && !seenIds.add(dedupKey)) return false;
      return true;
    }).toList();
  }

  /// Fetch latest doctors for a specific clinic from backend API and refresh cache.
  Future<List<DoctorModel>> fetchClinicDoctors(ClinicModel clinic) async {
    try {
      final rawList = await ApiService()
          .fetchClinicDentists(clinic.id, includeUnavailable: true);
      if (rawList.isNotEmpty) {
        final fetchedDocs = <DoctorModel>[];
        for (final item in rawList) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if ((map['clinic_id'] ?? map['clinicId'] ?? '')
                .toString()
                .trim()
                .isEmpty) {
              map['clinic_id'] = clinic.id;
            }
            if ((map['clinicName'] ?? '').toString().trim().isEmpty) {
              map['clinicName'] = clinic.clinicName;
            }
            final parsed = DoctorModel.fromJson(map);
            final idx = _allDoctors.indexWhere((d) =>
                (d.id.isNotEmpty && d.id == parsed.id) ||
                (d.userId.isNotEmpty && d.userId == parsed.userId));
            // Preserve existing non-generic full name if partial API payload lacked users.name
            final effectiveDoc = (idx >= 0 &&
                    (parsed.name.trim().isEmpty ||
                        parsed.name.trim().toLowerCase() == 'doctor') &&
                    _allDoctors[idx].name.trim().isNotEmpty &&
                    _allDoctors[idx].name.trim().toLowerCase() != 'doctor')
                ? DoctorModel.fromJson({...map, 'name': _allDoctors[idx].name})
                : parsed;
            fetchedDocs.add(effectiveDoc);
            if (idx >= 0) {
              _allDoctors[idx] = effectiveDoc;
            } else {
              _allDoctors.add(effectiveDoc);
            }
          }
        }
        _saveToStorage();
        notifyListeners();
        return fetchedDocs;
      }
    } catch (e) {
      debugPrint('Fetch clinic doctors error: $e');
    }
    return getDoctorsForClinic(clinic);
  }

  /// Immediately reflect a clinic association in local state while preserving complete doctor profile & full name.
  void assignDoctorToClinic({
    required String doctorId,
    required String clinicId,
    required String clinicName,
    String? clinicAddress,
  }) {
    final cleanDocId = doctorId.trim();
    if (cleanDocId.isEmpty) return;
    final idx = _allDoctors.indexWhere(
      (d) => d.id.trim() == cleanDocId || d.userId.trim() == cleanDocId,
    );
    if (idx < 0) return;
    final existing = _allDoctors[idx];
    _allDoctors[idx] = DoctorModel(
      id: existing.id,
      userId: existing.userId,
      clinicId: clinicId.trim(),
      name: existing.displayFullName,
      specialty: existing.specialty,
      department: existing.department,
      qualification: existing.qualification,
      experienceYears: existing.experienceYears,
      rating: existing.rating,
      reviewCount: existing.reviewCount,
      clinicName: clinicName.trim().isNotEmpty
          ? clinicName.trim()
          : existing.clinicName,
      phone: existing.phone,
      email: existing.email,
      status: existing.status,
      onlineStatus: existing.onlineStatus,
      verificationStatus: existing.verificationStatus,
      nextAvailableSlots: existing.nextAvailableSlots,
      consultationFee: existing.consultationFee,
      licenseNumber: existing.licenseNumber,
      photoBytes: existing.photoBytes,
      profileImageUrl: existing.profileImageUrl,
      clinicAddress: (clinicAddress != null && clinicAddress.trim().isNotEmpty)
          ? clinicAddress.trim()
          : existing.clinicAddress,
      pincode: existing.pincode,
      city: existing.city,
      state: existing.state,
      bio: existing.bio,
      languages: existing.languages,
      latitude: existing.latitude,
      longitude: existing.longitude,
      onlineConsultationEnabled: existing.onlineConsultationEnabled,
      inPersonConsultationEnabled: existing.inPersonConsultationEnabled,
      procedureFees: existing.procedureFees,
    );
    _saveToStorage();
    notifyListeners();
  }

  /// Associate an existing registered doctor to a clinic without deleting or duplicating accounts.
  Future<bool> associateDoctorToClinic({
    required ClinicModel clinic,
    required DoctorModel doctor,
  }) async {
    final docKey = doctor.id.isNotEmpty ? doctor.id : doctor.userId;
    final ok = await ApiService().associateClinicDoctorApi(
      clinicId: clinic.id,
      doctorId: docKey,
      clinicName: clinic.clinicName,
      specialty: doctor.specialty,
    );
    if (ok) {
      final idx = _allDoctors.indexWhere((d) =>
          d.id == doctor.id ||
          (doctor.userId.isNotEmpty && d.userId == doctor.userId));
      if (idx >= 0) {
        final existing = _allDoctors[idx];
        _allDoctors[idx] = DoctorModel(
          id: existing.id,
          userId: existing.userId,
          clinicId: clinic.id,
          name: existing.name,
          specialty: existing.specialty,
          qualification: existing.qualification,
          experienceYears: existing.experienceYears,
          rating: existing.rating,
          reviewCount: existing.reviewCount,
          clinicName: clinic.clinicName,
          phone: existing.phone,
          email: existing.email,
          status: existing.status,
          verificationStatus: existing.verificationStatus,
          nextAvailableSlots: existing.nextAvailableSlots,
          consultationFee: existing.consultationFee,
          licenseNumber: existing.licenseNumber,
          photoBytes: existing.photoBytes,
          clinicAddress: clinic.location,
          pincode: existing.pincode,
          city: existing.city,
          state: existing.state,
          bio: existing.bio,
          languages: existing.languages,
          latitude: existing.latitude,
          longitude: existing.longitude,
          procedureFees: existing.procedureFees,
        );
      }
      _saveToStorage();
      notifyListeners();
    }
    return ok;
  }

  /// Remove doctor from a clinic without deleting the doctor's global profile or patient records.
  Future<bool> removeDoctorFromClinicAssociation({
    required ClinicModel clinic,
    required DoctorModel doctor,
  }) async {
    final docKey = doctor.id.isNotEmpty ? doctor.id : doctor.userId;
    final ok = await ApiService().removeDoctorFromClinicApi(
      clinicId: clinic.id,
      doctorId: docKey,
    );
    if (ok) {
      final idx = _allDoctors.indexWhere((d) =>
          d.id == doctor.id ||
          (doctor.userId.isNotEmpty && d.userId == doctor.userId));
      if (idx >= 0) {
        final existing = _allDoctors[idx];
        _allDoctors[idx] = DoctorModel(
          id: existing.id,
          userId: existing.userId,
          clinicId: '',
          name: existing.name,
          specialty: existing.specialty,
          qualification: existing.qualification,
          experienceYears: existing.experienceYears,
          rating: existing.rating,
          reviewCount: existing.reviewCount,
          clinicName: '',
          phone: existing.phone,
          email: existing.email,
          status: existing.status,
          verificationStatus: existing.verificationStatus,
          nextAvailableSlots: existing.nextAvailableSlots,
          consultationFee: existing.consultationFee,
          licenseNumber: existing.licenseNumber,
          photoBytes: existing.photoBytes,
          clinicAddress: '',
          pincode: existing.pincode,
          city: existing.city,
          state: existing.state,
          bio: existing.bio,
          languages: existing.languages,
          latitude: existing.latitude,
          longitude: existing.longitude,
          procedureFees: existing.procedureFees,
        );
      }
      _saveToStorage();
      notifyListeners();
    }
    return ok;
  }

  Future<bool> registerClinic({
    required String clinicName,
    required String location,
    String pincode = '',
    List<String>? services,
    List<Map<String, dynamic>>? pricing,
  }) async {
    final res = await ApiService().createClinicProfile(
      clinicName: clinicName,
      location: location,
      pincode: pincode,
      services: services,
      pricing: pricing,
    );

    if (res['success'] == true) {
      await syncClinicsFromApi();
      return true;
    }
    return false;
  }

  static List<String> _parseLangRawList(dynamic rawLangs) {
    return ApiService.deduplicateLanguages(rawLangs);
  }

  static List<String> _extractDoctorLanguages(
      Map<dynamic, dynamic> dMap, Map<dynamic, dynamic> userObj) {
    final dLangs = _parseLangRawList(dMap['languages']);
    final uLangs = _parseLangRawList(userObj['languages']);
    List<String> metaLangs = [];
    final devToken = userObj['device_token']?.toString() ?? '';
    if (devToken.startsWith('{')) {
      try {
        final meta = jsonDecode(devToken);
        if (meta is Map && meta['languages'] != null) {
          metaLangs = _parseLangRawList(meta['languages']);
        }
      } catch (_) {}
    }

    if (dLangs.length > 1 ||
        (dLangs.length == 1 && dLangs.first.toLowerCase() != 'english')) {
      return dLangs;
    }
    if (uLangs.length > 1 ||
        (uLangs.length == 1 && uLangs.first.toLowerCase() != 'english')) {
      return uLangs;
    }
    if (metaLangs.isNotEmpty) {
      return metaLangs;
    }
    if (dLangs.isNotEmpty) return dLangs;
    if (uLangs.isNotEmpty) return uLangs;
    return const ['English'];
  }

  Future<void> syncDoctorsFromApi({
    bool? includeUnavailable,
    bool? adminView,
    bool forceRefresh = false,
  }) {
    final effectiveAdminView = adminView ?? _isEffectiveAdminContext;
    final shouldIncludeUnavailable = includeUnavailable ?? true;
    final syncKey =
        'doctors_${effectiveAdminView ? "admin" : "pub"}_${shouldIncludeUnavailable ? "all" : "avail"}';
    if (!forceRefresh) {
      return _dedupSync(
        syncKey,
        () => _runSyncDoctorsFromApi(
          effectiveAdminView: effectiveAdminView,
          shouldIncludeUnavailable: shouldIncludeUnavailable,
        ),
      );
    }
    return _runSyncDoctorsFromApi(
      effectiveAdminView: effectiveAdminView,
      shouldIncludeUnavailable: shouldIncludeUnavailable,
    );
  }

  Future<void> _runSyncDoctorsFromApi({
    required bool effectiveAdminView,
    required bool shouldIncludeUnavailable,
  }) async {
    final int requestSeq = ++_doctorsSyncSeq;
    try {
      final api = _api;
      final apiDentists = effectiveAdminView
          ? await api.fetchAdminDentists()
          : await api.fetchDentists(
              includeUnavailable: shouldIncludeUnavailable);

      // Guard against stale / out-of-order responses overwriting newer results
      if (requestSeq != _doctorsSyncSeq) {
        return;
      }
      // Never allow a public/non-admin response to overwrite the Admin doctors list
      if (!effectiveAdminView && _isEffectiveAdminContext) {
        return;
      }

      if (apiDentists.isNotEmpty || api.lastFetchDentistsSucceeded) {
        final seenIds = <String>{};
        final seenUserIds = <String>{};
        final seenEmails = <String>{};
        final freshDoctors = <DoctorModel>[];
        for (final dMap in apiDentists) {
          if (dMap is! Map) continue;
          final id = dMap['id']?.toString().trim() ??
              dMap['_id']?.toString().trim() ??
              '';
          final userObj = dMap['users'] ?? dMap['user'] ?? {};
          final clinicObj = dMap['clinics'] ?? dMap['clinic'] ?? {};

          var resolvedFullName = DoctorModel.resolveFullName(dMap);
          if (resolvedFullName.isEmpty ||
              resolvedFullName.toLowerCase() == 'doctor') {
            final cNameStr = (clinicObj['clinic_name'] ??
                    clinicObj['name'] ??
                    dMap['clinicName'] ??
                    '')
                .toString()
                .trim();
            resolvedFullName = cNameStr.isNotEmpty
                ? DoctorModel.formatDoctorDisplayName(cNameStr)
                : 'Medical Doctor';
          }
          final formattedName = resolvedFullName;
          final email = DoctorModel.sanitizeDisplayEmail(
              dMap['email'] ?? userObj['email'] ?? '');
          final parsedClinicPhone =
              (dMap['clinicPhone'] ?? dMap['clinic_phone'] ?? '')
                  .toString()
                  .trim();
          final parsedClinicCc = (dMap['clinicPhoneCountryCode'] ??
                  dMap['clinic_phone_country_code'] ??
                  '+91')
              .toString()
              .trim();
          final parsedPersonalPhone =
              (dMap['personalPhone'] ?? dMap['personal_phone'] ?? '')
                  .toString()
                  .trim();
          final parsedPersonalCc = (dMap['personalPhoneCountryCode'] ??
                  dMap['personal_phone_country_code'] ??
                  '+91')
              .toString()
              .trim();
          final phone = (dMap['clinicPhoneFormatted'] ??
                  (parsedClinicPhone.isNotEmpty
                      ? '${parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91'} $parsedClinicPhone'
                      : (dMap['phone'] ?? '')))
              .toString()
              .trim();
          final parsedSameContact = dMap['useSameContactNumber'] == true ||
              dMap['use_same_contact_number'] == true;
          final parsedCanViewPersonal = dMap['canViewPersonalPhone'] == true ||
              parsedPersonalPhone.isNotEmpty;
          final rawSpec =
              (dMap['speciality'] ?? dMap['specialty'] ?? '').toString().trim();
          final specialty = rawSpec.isNotEmpty ? rawSpec : 'General Medicine';
          final licNum = (dMap['license_number'] ?? dMap['licenseNumber'] ?? '')
              .toString();
          final resolvedClinicId =
              (dMap['clinic_id'] ?? dMap['clinicId'] ?? clinicObj['id'] ?? '')
                  .toString()
                  .trim();
          final cName = (dMap['clinicName'] ??
                  clinicObj['clinic_name'] ??
                  clinicObj['name'] ??
                  '')
              .toString();
          final cLoc = (dMap['clinicAddress'] ??
                  dMap['clinic_address'] ??
                  clinicObj['address'] ??
                  clinicObj['location'] ??
                  dMap['location'] ??
                  '')
              .toString();
          final docBio = (dMap['bio'] ??
                  dMap['about'] ??
                  dMap['description'] ??
                  userObj['bio'] ??
                  '')
              .toString();

          final doctorState =
              (dMap['state'] ?? clinicObj['state'] ?? userObj['state'] ?? '')
                  .toString();
          final doctorCity =
              (dMap['city'] ?? clinicObj['city'] ?? userObj['city'] ?? '')
                  .toString();
          final doctorPincode = (dMap['pincode'] ??
                  clinicObj['pincode'] ??
                  userObj['pincode'] ??
                  dMap['postal_code'] ??
                  '')
              .toString();
          final rawLat =
              dMap['latitude'] ?? clinicObj['latitude'] ?? userObj['latitude'];
          final rawLng = dMap['longitude'] ??
              clinicObj['longitude'] ??
              userObj['longitude'];
          final lat =
              rawLat != null ? double.tryParse(rawLat.toString()) : null;
          final lng =
              rawLng != null ? double.tryParse(rawLng.toString()) : null;
          final distKm = dMap['distanceKm'] != null
              ? double.tryParse(dMap['distanceKm'].toString())
              : null;

          final List<String> doctorLangs = _extractDoctorLanguages(
            dMap,
            userObj is Map ? userObj : <String, dynamic>{},
          );

          final doctorUserId =
              (dMap['user_id'] ?? userObj['id'] ?? '').toString().trim();

          final emailLower = email.toLowerCase();
          if (id.isNotEmpty && !seenIds.add(id)) continue;
          if (doctorUserId.isNotEmpty && !seenUserIds.add(doctorUserId)) {
            continue;
          }
          if (emailLower.isNotEmpty && !seenEmails.add(emailLower)) continue;

          final parsedPhoto = DoctorModel.parseProfilePhoto(
            userObj['biometric_token'] ??
                dMap['profilePhoto'] ??
                dMap['profile_photo'] ??
                dMap['profileImageUrl'] ??
                dMap['photo'] ??
                dMap['avatar'] ??
                userObj['avatar'] ??
                '',
          );
          final Uint8List? docPhotoBytes = parsedPhoto.bytes;
          final String? docPhotoUrl = parsedPhoto.url;

          final rawSlots = dMap['slots'] ??
              dMap['available_slots'] ??
              dMap['nextAvailableSlots'];
          final List<String> parsedSlots = rawSlots is List
              ? rawSlots
                  .map((s) => s.toString().trim())
                  .where((s) => s.isNotEmpty)
                  .toList()
              : <String>[];

          final parsedQual =
              (dMap['qualifications'] ?? dMap['qualification'] ?? '')
                  .toString()
                  .trim();
          final parsedModes = DoctorModel.parseConsultationModes(dMap);

          final parsedDept = (dMap['department'] ?? '').toString().trim();
          final parsedDistrict = (dMap['district'] ??
                  dMap['district_name'] ??
                  clinicObj['district'] ??
                  userObj['district'] ??
                  '')
              .toString()
              .trim();
          final parsedDistrictId = (dMap['districtId'] ??
                  dMap['district_id'] ??
                  clinicObj['district_id'] ??
                  userObj['district_id'] ??
                  '')
              .toString()
              .trim();
          final parsedAssocClinics =
              DoctorModel.parseAssociatedClinics(dMap['associatedClinics']);
          final parsedIsDeleted = dMap['is_deleted'] == true ||
              dMap['isDeleted'] == true ||
              (userObj is Map &&
                  (userObj['is_deleted'] == true ||
                      userObj['isDeleted'] == true));
          final parsedAccountStatus = (dMap['accountStatus'] ??
                  dMap['account_status'] ??
                  (userObj is Map ? userObj['status'] : null) ??
                  'ACTIVE')
              .toString()
              .trim()
              .toUpperCase();
          final parsedReviews = int.tryParse(
                  (dMap['reviews_count'] ?? dMap['reviewCount'] ?? 0)
                      .toString()) ??
              0;
          final parsedRating = parsedReviews > 0
              ? (double.tryParse((dMap['rating'] ?? 0).toString()) ?? 0.0)
              : 0.0;

          freshDoctors.add(DoctorModel(
            id: id.isNotEmpty ? id : 'DOC-${100 + freshDoctors.length + 1}',
            userId: doctorUserId,
            clinicId: resolvedClinicId,
            name: formattedName,
            specialty: specialty,
            department: parsedDept,
            qualification: parsedQual.isNotEmpty
                ? parsedQual
                : MedicalSpecialtyModel.getDefaultQualificationForSpecialty(
                    specialty),
            experienceYears: int.tryParse(
                    (dMap['experience_years'] ?? dMap['experienceYears'] ?? '0')
                        .toString()) ??
                0,
            rating: parsedRating,
            reviewCount: parsedReviews,
            clinicName: cName,
            clinicAddress: cLoc,
            phone: phone,
            personalPhone: parsedPersonalPhone,
            personalPhoneCountryCode:
                parsedPersonalCc.isNotEmpty ? parsedPersonalCc : '+91',
            clinicPhone: parsedClinicPhone,
            clinicPhoneCountryCode:
                parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91',
            useSameContactNumber: parsedSameContact,
            canViewPersonalPhone: parsedCanViewPersonal,
            email: email,
            status:
                (dMap['availability_status'] ?? dMap['status'] ?? 'Available')
                    .toString(),
            onlineStatus: (dMap['onlineStatus'] ?? dMap['online_status'] ?? '')
                .toString(),
            verificationStatus: (dMap['verificationStatus'] ??
                    dMap['verification_status'] ??
                    'PENDING_VERIFICATION')
                .toString(),
            nextAvailableSlots: parsedSlots,
            consultationFee:
                (dMap['consultation_fee'] ?? dMap['consultationFee'] ?? '')
                    .toString(),
            licenseNumber: licNum,
            photoBytes: docPhotoBytes,
            profileImageUrl: docPhotoUrl,
            state: doctorState,
            city: doctorCity,
            pincode: doctorPincode,
            district: parsedDistrict,
            districtId: parsedDistrictId,
            bio: docBio,
            languages: doctorLangs,
            latitude: lat,
            longitude: lng,
            distanceKm: distKm,
            onlineConsultationEnabled: parsedModes.online,
            inPersonConsultationEnabled: parsedModes.inPerson,
            isDeleted: parsedIsDeleted,
            accountStatus: parsedAccountStatus,
            associatedClinics: parsedAssocClinics,
          ));
        }
        _allDoctors
          ..clear()
          ..addAll(freshDoctors);
      }
      final authUser = SupabaseService.safeCurrentUser;
      if (authUser != null &&
          authUser.email != null &&
          authUser.email!.isNotEmpty) {
        final authEmailLower = authUser.email!.toLowerCase();
        final authName = (authUser.userMetadata?['name'] ?? '')
            .toString()
            .replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
            .trim()
            .toLowerCase();
        for (final d in _allDoctors) {
          final dNameClean = d.name
              .replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
              .trim()
              .toLowerCase();
          if (d.email.toLowerCase() == authEmailLower ||
              (d.id.isNotEmpty && d.id == authUser.id) ||
              (d.userId.isNotEmpty && d.userId == authUser.id) ||
              (authName.isNotEmpty && dNameClean == authName)) {
            currentDoctor = d;
            break;
          }
        }
      }
      if (currentDoctor != null) {
        final match = _allDoctors.firstWhere(
          (d) =>
              (currentDoctor!.id.isNotEmpty && d.id == currentDoctor!.id) ||
              (d.userId.isNotEmpty && d.userId == currentDoctor!.userId) ||
              (d.email.isNotEmpty &&
                  d.email.toLowerCase() ==
                      currentDoctor!.email.toLowerCase()) ||
              (d.name.isNotEmpty &&
                  d.name.toLowerCase() == currentDoctor!.name.toLowerCase()),
          orElse: () => currentDoctor!,
        );
        currentDoctor = match;
      }
      _saveToStorage();
      notifyListeners();
      if (_isDentistMode) {
        syncDentistAssignedRequestsFromApi();
      }
    } catch (e) {
      debugPrint('Sync doctors error: $e');
    }
  }

  /// Fetch doctors from API with explicit success/authority flags without mutating [_allDoctors].
  Future<Map<String, dynamic>> fetchDoctorsFilteredWithResult({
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
    try {
      final apiRes = await ApiService().fetchDentistsWithStatus(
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
      final apiDentists =
          List<dynamic>.from((apiRes['dentists'] as List?) ?? const []);
      final filtered = <DoctorModel>[];
      final seenIds = <String>{};
      final seenUserIds = <String>{};
      for (final dMap in apiDentists) {
        if (dMap is! Map) continue;
        final id =
            (dMap['id']?.toString() ?? dMap['_id']?.toString() ?? '').trim();
        final userObj = dMap['users'] ?? dMap['user'] ?? {};
        final clinicObj = dMap['clinics'] ?? dMap['clinic'] ?? {};
        final doctorUserId =
            (dMap['user_id'] ?? userObj['id'] ?? '').toString().trim();
        if (id.isNotEmpty && !seenIds.add(id)) continue;
        if (doctorUserId.isNotEmpty && !seenUserIds.add(doctorUserId)) continue;

        final name = (userObj['name'] ?? dMap['name'] ?? 'Dentist').toString();
        final email = DoctorModel.sanitizeDisplayEmail(
            dMap['email'] ?? userObj['email'] ?? '');
        final parsedClinicPhone =
            (dMap['clinicPhone'] ?? dMap['clinic_phone'] ?? '')
                .toString()
                .trim();
        final parsedClinicCc = (dMap['clinicPhoneCountryCode'] ??
                dMap['clinic_phone_country_code'] ??
                '+91')
            .toString()
            .trim();
        final parsedPersonalPhone =
            (dMap['personalPhone'] ?? dMap['personal_phone'] ?? '')
                .toString()
                .trim();
        final parsedPersonalCc = (dMap['personalPhoneCountryCode'] ??
                dMap['personal_phone_country_code'] ??
                '+91')
            .toString()
            .trim();
        final phone = (dMap['clinicPhoneFormatted'] ??
                (parsedClinicPhone.isNotEmpty
                    ? '${parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91'} $parsedClinicPhone'
                    : (dMap['phone'] ?? '')))
            .toString()
            .trim();
        final parsedSameContact = dMap['useSameContactNumber'] == true ||
            dMap['use_same_contact_number'] == true;
        final parsedCanViewPersonal = dMap['canViewPersonalPhone'] == true ||
            parsedPersonalPhone.isNotEmpty;
        final spec =
            (dMap['speciality'] ?? dMap['specialty'] ?? 'General Dentistry')
                .toString();
        final licNum =
            (dMap['license_number'] ?? dMap['licenseNumber'] ?? 'DEN-LIC-REG')
                .toString();
        final cName = (dMap['clinicName'] ??
                clinicObj['clinic_name'] ??
                clinicObj['name'] ??
                '')
            .toString();
        final cLoc = (dMap['clinicAddress'] ??
                dMap['clinic_address'] ??
                clinicObj['address'] ??
                clinicObj['location'] ??
                dMap['location'] ??
                '')
            .toString();
        final docBio = (dMap['bio'] ??
                dMap['about'] ??
                dMap['description'] ??
                userObj['bio'] ??
                '')
            .toString();
        final doctorState =
            (dMap['state'] ?? clinicObj['state'] ?? userObj['state'] ?? '')
                .toString();
        final doctorCity =
            (dMap['city'] ?? clinicObj['city'] ?? userObj['city'] ?? '')
                .toString();
        final doctorPincode = (dMap['pincode'] ??
                clinicObj['pincode'] ??
                userObj['pincode'] ??
                dMap['postal_code'] ??
                '')
            .toString();
        final rawLat =
            dMap['latitude'] ?? clinicObj['latitude'] ?? userObj['latitude'];
        final rawLng =
            dMap['longitude'] ?? clinicObj['longitude'] ?? userObj['longitude'];
        final lat = rawLat != null ? double.tryParse(rawLat.toString()) : null;
        final lng = rawLng != null ? double.tryParse(rawLng.toString()) : null;
        final distKm = dMap['distanceKm'] != null
            ? double.tryParse(dMap['distanceKm'].toString())
            : null;

        final parsedPhoto = DoctorModel.parseProfilePhoto(
          userObj['biometric_token'] ??
              dMap['profilePhoto'] ??
              dMap['profile_photo'] ??
              dMap['profileImageUrl'] ??
              dMap['photo'] ??
              dMap['avatar'] ??
              userObj['avatar'] ??
              '',
        );
        final Uint8List? docPhotoBytes = parsedPhoto.bytes;
        final String? docPhotoUrl = parsedPhoto.url;

        final rawSlots = dMap['slots'] ??
            dMap['available_slots'] ??
            dMap['nextAvailableSlots'];
        final List<String> parsedSlots = rawSlots is List
            ? rawSlots
                .map((s) => s.toString().trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];

        final List<String> doctorLangs = _extractDoctorLanguages(
          dMap,
          userObj is Map ? userObj : <String, dynamic>{},
        );

        final formattedName = name.startsWith('Dr.') ? name : 'Dr. $name';
        final resolvedClinicId =
            (dMap['clinic_id'] ?? dMap['clinicId'] ?? clinicObj['id'] ?? '')
                .toString()
                .trim();
        final parsedQual =
            (dMap['qualifications'] ?? dMap['qualification'] ?? '')
                .toString()
                .trim();
        final parsedModes = DoctorModel.parseConsultationModes(dMap);

        filtered.add(DoctorModel(
          id: id.isNotEmpty ? id : 'DOC-${filtered.length + 1}',
          userId: doctorUserId,
          clinicId: resolvedClinicId,
          name: formattedName,
          specialty: spec,
          qualification: parsedQual.isNotEmpty
              ? parsedQual
              : MedicalSpecialtyModel.getDefaultQualificationForSpecialty(spec),
          experienceYears: int.tryParse(
                  (dMap['experience_years'] ?? dMap['experienceYears'] ?? '0')
                      .toString()) ??
              0,
          rating: (dMap['rating'] ?? 5.0).toDouble(),
          reviewCount: dMap['reviews_count'] ?? 0,
          clinicName: cName,
          clinicAddress: cLoc,
          phone: phone,
          personalPhone: parsedPersonalPhone,
          personalPhoneCountryCode:
              parsedPersonalCc.isNotEmpty ? parsedPersonalCc : '+91',
          clinicPhone: parsedClinicPhone,
          clinicPhoneCountryCode:
              parsedClinicCc.isNotEmpty ? parsedClinicCc : '+91',
          useSameContactNumber: parsedSameContact,
          canViewPersonalPhone: parsedCanViewPersonal,
          email: email,
          status: (dMap['availability_status'] ?? dMap['status'] ?? 'Available')
              .toString(),
          onlineStatus:
              (dMap['onlineStatus'] ?? dMap['online_status'] ?? '').toString(),
          verificationStatus: (dMap['verificationStatus'] ??
                  dMap['verification_status'] ??
                  'VERIFIED')
              .toString(),
          nextAvailableSlots: parsedSlots,
          consultationFee:
              (dMap['consultation_fee'] ?? dMap['consultationFee'] ?? '')
                  .toString(),
          licenseNumber: licNum,
          photoBytes: docPhotoBytes,
          profileImageUrl: docPhotoUrl,
          state: doctorState,
          city: doctorCity,
          pincode: doctorPincode,
          bio: docBio,
          languages: doctorLangs,
          latitude: lat,
          longitude: lng,
          distanceKm: distKm,
          onlineConsultationEnabled: parsedModes.online,
          inPersonConsultationEnabled: parsedModes.inPerson,
        ));
      }
      return {
        'success': apiRes['success'] == true,
        'isAuthoritative': apiRes['isAuthoritative'] == true,
        'fromFallback': apiRes['fromFallback'] == true,
        'doctors': filtered,
        'availableLanguages': List<String>.from(
            (apiRes['availableLanguages'] as List?) ?? const []),
        'message': apiRes['message'],
      };
    } catch (e) {
      debugPrint('fetchDoctorsFiltered error: $e');
      return {
        'success': false,
        'isAuthoritative': false,
        'fromFallback': true,
        'doctors': const <DoctorModel>[],
        'availableLanguages': const <String>[],
        'message': 'Unable to reach search service right now.',
      };
    }
  }

  /// Fetch doctors from API filtered by state, city, pincode, specialty, availability,
  /// consultationMode, date, timeSlot, language, search, coordinates and pagination.
  /// Returns filtered list without modifying the global [_allDoctors] cache.
  Future<List<DoctorModel>> fetchDoctorsFiltered({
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
    final res = await fetchDoctorsFilteredWithResult(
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
    return List<DoctorModel>.from(
        (res['doctors'] as List?) ?? const <DoctorModel>[]);
  }

  Future<void> syncAppointmentsFromApi() =>
      _dedupSync('appointments', _runSyncAppointmentsFromApi);

  Future<void> _runSyncAppointmentsFromApi() async {
    final int seq = ++_appointmentsSyncSeq;
    if (_isDentistMode) {
      _isSyncingDoctorActivity = true;
      notifyListeners();
    }
    try {
      final sess = SessionService().currentSession;
      final sessRoleLower = (sess?.role ?? '').trim().toLowerCase();
      final isClinicSession = _isClinicMode || sessRoleLower.contains('clinic');
      final pId = currentPatient.id.isNotEmpty
          ? currentPatient.id
          : (sessRoleLower == 'patient' && (sess?.userId.isNotEmpty ?? false)
              ? sess!.userId
              : (!isClinicSession && !_isDentistMode ? _safeAuthUserId : null));

      // Build complete set of doctor identifiers (both dentists.id and users.id) for the logged-in doctor
      final myDoctorIds = <String>{};
      if (currentDoctor != null) {
        if (currentDoctor!.id.isNotEmpty) myDoctorIds.add(currentDoctor!.id);
        if (currentDoctor!.userId.isNotEmpty) {
          myDoctorIds.add(currentDoctor!.userId);
        }
      }
      if ((_isDentistMode ||
              sessRoleLower == 'dentist' ||
              sessRoleLower == 'doctor') &&
          (sess?.userId.isNotEmpty ?? false)) {
        myDoctorIds.add(sess!.userId);
      }
      if (_isDentistMode && (_safeAuthUserId?.isNotEmpty ?? false)) {
        myDoctorIds.add(_safeAuthUserId!);
      }
      for (final d in _allDoctors) {
        final emailMatches = currentDoctor != null &&
            currentDoctor!.email.isNotEmpty &&
            d.email.isNotEmpty &&
            d.email.toLowerCase() == currentDoctor!.email.toLowerCase();
        final phoneMatches = currentDoctor != null &&
            currentDoctor!.phone.isNotEmpty &&
            d.phone.isNotEmpty &&
            d.phone.replaceAll(RegExp(r'\D'), '') ==
                currentDoctor!.phone.replaceAll(RegExp(r'\D'), '');
        final idMatches = myDoctorIds.contains(d.id) ||
            (d.userId.isNotEmpty && myDoctorIds.contains(d.userId));
        if (idMatches || emailMatches || phoneMatches) {
          if (d.id.isNotEmpty) myDoctorIds.add(d.id);
          if (d.userId.isNotEmpty) myDoctorIds.add(d.userId);
          // Upgrade currentDoctor.id to dentists.id if it was set to users.id at login
          if (currentDoctor != null &&
              d.id.isNotEmpty &&
              currentDoctor!.id != d.id) {
            currentDoctor = DoctorModel(
              id: d.id,
              userId: d.userId.isNotEmpty ? d.userId : currentDoctor!.id,
              name:
                  currentDoctor!.name.isNotEmpty ? currentDoctor!.name : d.name,
              specialty: currentDoctor!.specialty.isNotEmpty
                  ? currentDoctor!.specialty
                  : d.specialty,
              qualification: currentDoctor!.qualification.isNotEmpty
                  ? currentDoctor!.qualification
                  : d.qualification,
              experienceYears: currentDoctor!.experienceYears,
              rating: currentDoctor!.rating,
              reviewCount: currentDoctor!.reviewCount,
              clinicName: currentDoctor!.clinicName.isNotEmpty
                  ? currentDoctor!.clinicName
                  : d.clinicName,
              phone: currentDoctor!.phone.isNotEmpty
                  ? currentDoctor!.phone
                  : d.phone,
              email: currentDoctor!.email.isNotEmpty
                  ? currentDoctor!.email
                  : d.email,
              status: d.status.isNotEmpty ? d.status : currentDoctor!.status,
              verificationStatus: d.verificationStatus,
              nextAvailableSlots: currentDoctor!.nextAvailableSlots,
              consultationFee: currentDoctor!.consultationFee,
              licenseNumber: currentDoctor!.licenseNumber,
              photoBytes: currentDoctor!.photoBytes ?? d.photoBytes,
              profileImageUrl:
                  currentDoctor!.profileImageUrl ?? d.profileImageUrl,
              clinicAddress: currentDoctor!.clinicAddress.isNotEmpty
                  ? currentDoctor!.clinicAddress
                  : d.clinicAddress,
              pincode: currentDoctor!.pincode.isNotEmpty
                  ? currentDoctor!.pincode
                  : d.pincode,
              city:
                  currentDoctor!.city.isNotEmpty ? currentDoctor!.city : d.city,
              state: currentDoctor!.state.isNotEmpty
                  ? currentDoctor!.state
                  : d.state,
              bio: currentDoctor!.bio.isNotEmpty ? currentDoctor!.bio : d.bio,
              languages: currentDoctor!.languages.isNotEmpty
                  ? currentDoctor!.languages
                  : d.languages,
            );
          }
        }
      }

      final String? dId = currentDoctor?.id.isNotEmpty == true
          ? currentDoctor!.id
          : (currentDoctor?.userId.isNotEmpty == true
              ? currentDoctor!.userId
              : (myDoctorIds.isNotEmpty ? myDoctorIds.first : null));

      final String? cId = isClinicSession
          ? (_authenticatedClinicId.isNotEmpty
              ? _authenticatedClinicId
              : (resolveClinic()?.id.isNotEmpty == true
                  ? resolveClinic()!.id
                  : ((sess?.userId.isNotEmpty ?? false)
                      ? sess!.userId
                      : (_authenticatedClinicName.isNotEmpty
                          ? _authenticatedClinicName
                          : _safeAuthUserId))))
          : null;

      final fetchRes = _isDentistMode
          ? (dId != null
              ? await _api.fetchAppointmentsWithStatus(dentistId: dId)
              : {'success': false, 'appointments': <dynamic>[]})
          : (isClinicSession
              ? (cId != null && cId.isNotEmpty
                  ? await _api.fetchAppointmentsWithStatus(clinicId: cId)
                  : {'success': false, 'appointments': <dynamic>[]})
              : (pId != null
                  ? await _api.fetchAppointmentsWithStatus(patientId: pId)
                  : {'success': false, 'appointments': <dynamic>[]}));

      final bool remoteSucceeded = fetchRes['success'] == true;
      final List<dynamic> list =
          List<dynamic>.from(fetchRes['appointments'] ?? const []);

      // Discard stale out-of-order response if a newer appointments sync already started
      if (seq != _appointmentsSyncSeq) return;

      if (!remoteSucceeded) {
        // Network error or backend failure: NEVER wipe valid cached appointments!
        if (_isDentistMode) {
          _isSyncingDoctorActivity = false;
          _doctorActivitySyncError =
              'Unable to refresh recent patient activity. Showing last synced records.';
          notifyListeners();
        }
        return;
      }

      if (_isDentistMode) {
        _isSyncingDoctorActivity = false;
        _hasSyncedDoctorActivity = true;
        _doctorActivitySyncError = null;
      }

      final Set<String> apiApptIds = list
          .whereType<Map>()
          .map((item) => (item['_id'] ?? item['id'] ?? '').toString().trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      _syncedAppointmentIds
        ..clear()
        ..addAll(apiApptIds);

      const apptStatusTokens = {
        'PENDING',
        'CONFIRMED',
        'ACCEPTED',
        'RESCHEDULED',
        'IN_PROGRESS',
        'DELAYED',
        'CANCELLED',
        'NO_SHOW',
        'REJECTED',
        'COMPLETED',
      };
      _requests.removeWhere((r) {
        if (apiApptIds.contains(r.id)) return false;
        if (_syncedProblemRequestIds.contains(r.id)) return false;
        final isScheduledAppt = r.problemDescription.startsWith('Scheduled ') &&
            apptStatusTokens.contains(r.status.trim().toUpperCase());
        return isScheduledAppt || r.id.startsWith('APT-');
      });

      if (list.isEmpty) {
        if (_isDentistMode && myDoctorIds.isNotEmpty) {
          _requests.removeWhere((r) {
            final aId = (r.assignedDoctorId ?? '').trim();
            return aId.isNotEmpty && !myDoctorIds.contains(aId);
          });
        }
        _saveToStorage();
        notifyListeners();
        return;
      }

      for (final item in list) {
        if (item is! Map) continue;
        final itemPatientId =
            (item['patient_id'] ?? item['patientId'] ?? item['patient']?['id'])
                ?.toString();
        final selectedDocMap = item['selectedDoctor'] is Map
            ? Map<String, dynamic>.from(item['selectedDoctor'])
            : <String, dynamic>{};
        final dentistMap = item['dentist'] is Map
            ? Map<String, dynamic>.from(item['dentist'])
            : <String, dynamic>{};
        final dentistUserMap = dentistMap['users'] is Map
            ? Map<String, dynamic>.from(dentistMap['users'])
            : <String, dynamic>{};
        final dentistClinicMap = dentistMap['clinics'] is Map
            ? Map<String, dynamic>.from(dentistMap['clinics'])
            : <String, dynamic>{};
        final itemDentistId = (item['dentist_id'] ??
                item['dentistId'] ??
                selectedDocMap['id'] ??
                dentistMap['id'])
            ?.toString();
        final itemDentistUserId = (selectedDocMap['user_id'] ??
                dentistMap['user_id'] ??
                dentistUserMap['id'])
            ?.toString();

        final authUser = SupabaseService.safeCurrentUser;
        final isAdmin = _isAdminMode ||
            _isSubAdminMode ||
            (authUser?.email != null &&
                authUser!.email!.toLowerCase().contains('admin')) ||
            currentPatient.email.toLowerCase().contains('admin');

        if (_isDentistMode && myDoctorIds.isNotEmpty) {
          final matchesId = (itemDentistId != null &&
                  itemDentistId.isNotEmpty &&
                  myDoctorIds.contains(itemDentistId)) ||
              (itemDentistUserId != null &&
                  itemDentistUserId.isNotEmpty &&
                  myDoctorIds.contains(itemDentistUserId));
          if (!matchesId) {
            continue; // Strict doctor isolation: skip unassigned or other doctors' appointments
          }
        }

        if (!isAdmin &&
            !_isDentistMode &&
            !isClinicSession &&
            pId != null &&
            pId.isNotEmpty &&
            itemPatientId != null &&
            itemPatientId.isNotEmpty &&
            itemPatientId != pId &&
            !itemPatientId.contains(pId)) {
          continue; // Skip appointments belonging to another patient
        }

        final reqId = (item['_id'] ??
                item['id'] ??
                'REQ-${item['patient_id']}-${DateTime.now().millisecondsSinceEpoch}')
            .toString();

        final patientObj = item['patient'] is Map
            ? Map<String, dynamic>.from(item['patient'])
            : (item['users'] is Map
                ? Map<String, dynamic>.from(item['users'])
                : <String, dynamic>{});
        String rawPName = '';
        for (final candidate in [
          patientObj['name'],
          item['patient_name'],
          item['patientName'],
        ]) {
          final s = (candidate ?? '').toString().trim();
          final lower = s.toLowerCase();
          if (s.isNotEmpty &&
              lower != 'patient' &&
              lower != 'patient consultation' &&
              lower != 'null' &&
              !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
            rawPName = s;
            break;
          }
        }
        final String pName =
            rawPName.isNotEmpty ? rawPName : 'Patient Consultation';

        final String pPhone = (patientObj['phone'] ??
                item['patient_phone'] ??
                item['phone'] ??
                (currentPatient.phone.isNotEmpty ? currentPatient.phone : ''))
            .toString()
            .trim();
        final String pEmail =
            (patientObj['email'] ?? item['patient_email'] ?? '')
                .toString()
                .trim();
        final String pCity =
            (patientObj['city'] ?? item['patient_city'] ?? currentPatient.city)
                .toString()
                .trim();
        final String pPincode = (patientObj['pincode'] ??
                item['patient_pincode'] ??
                currentPatient.pincode)
            .toString()
            .trim();
        final String pAge =
            (patientObj['age'] ?? item['patient_age'] ?? '').toString().trim();
        final String pGender =
            (patientObj['gender'] ?? item['patient_gender'] ?? '')
                .toString()
                .trim();
        final String pBloodGroup =
            (patientObj['bloodGroup'] ?? patientObj['blood_group'] ?? '')
                .toString()
                .trim();
        final List<String> pLanguages = PatientProfile.parseLanguages(
          patientObj['languages'] ??
              item['patient_languages'] ??
              item['patientLanguages'],
          preferredFallback: patientObj['preferredLanguage'] ??
              patientObj['preferred_language'] ??
              item['patient_preferred_language'] ??
              item['patientPreferredLanguage'],
        );

        final isDoctorOrStaffAccount = (itemPatientId != null &&
                itemPatientId.isNotEmpty &&
                (_allDoctors.any((d) =>
                        d.id == itemPatientId || d.userId == itemPatientId) ||
                    _subAdmins.any(
                        (s) => (s['id'] ?? '').toString() == itemPatientId))) ||
            (pEmail.isNotEmpty &&
                (_allDoctors.any((d) =>
                        d.email.isNotEmpty &&
                        d.email.toLowerCase() == pEmail.toLowerCase()) ||
                    pEmail.toLowerCase().contains('admin'))) ||
            pName.toLowerCase().startsWith('dr.');

        if (!isDoctorOrStaffAccount &&
            ((itemPatientId != null && itemPatientId.isNotEmpty) ||
                (pName.isNotEmpty && pName != 'Patient Consultation'))) {
          final existingPatIdx = _allPatients.indexWhere(
            (p) =>
                (itemPatientId != null &&
                    itemPatientId.isNotEmpty &&
                    p.id == itemPatientId) ||
                (pPhone.isNotEmpty && p.phone == pPhone) ||
                (pEmail.isNotEmpty &&
                    p.email.isNotEmpty &&
                    p.email.toLowerCase() == pEmail.toLowerCase()) ||
                (pName.isNotEmpty &&
                    p.name.trim().toLowerCase() == pName.trim().toLowerCase()),
          );
          if (existingPatIdx != -1) {
            final ep = _allPatients[existingPatIdx];
            final epNameLower = ep.name.trim().toLowerCase();
            if ((epNameLower.isEmpty ||
                    epNameLower == 'patient' ||
                    epNameLower == 'patient consultation') &&
                rawPName.isNotEmpty) {
              ep.name = rawPName;
            }
            if (pPhone.isNotEmpty && ep.phone.isEmpty) ep.phone = pPhone;
            if (pEmail.isNotEmpty && ep.email.isEmpty) ep.email = pEmail;
            if (pCity.isNotEmpty && ep.city.isEmpty) ep.city = pCity;
            if (pPincode.isNotEmpty && ep.pincode.isEmpty) {
              ep.pincode = pPincode;
            }
            if (pAge.isNotEmpty && ep.age.isEmpty) ep.age = pAge;
            if (pGender.isNotEmpty && ep.gender.isEmpty) ep.gender = pGender;
            if (pBloodGroup.isNotEmpty && ep.bloodGroup.isEmpty) {
              ep.bloodGroup = pBloodGroup;
            }
            if (pLanguages.isNotEmpty ||
                patientObj.containsKey('languages') ||
                item.containsKey('patient_languages')) {
              ep.languages = pLanguages;
            }
          } else if (itemPatientId != null && itemPatientId.isNotEmpty) {
            _allPatients.add(
              PatientProfile(
                id: itemPatientId,
                name: pName,
                phone: pPhone,
                email: pEmail,
                city: pCity,
                pincode: pPincode,
                age: pAge,
                gender: pGender,
                bloodGroup: pBloodGroup,
                languages: pLanguages,
              ),
            );
          }
        }

        DoctorModel? matchedDoc;
        if (itemDentistId != null && itemDentistId.isNotEmpty) {
          matchedDoc = _allDoctors
              .where((d) =>
                  d.id == itemDentistId ||
                  d.userId == itemDentistId ||
                  (itemDentistUserId != null &&
                      (d.id == itemDentistUserId ||
                          d.userId == itemDentistUserId)))
              .firstOrNull;
        }

        String rawDocName = (selectedDocMap['name'] ??
                item['dentist_name'] ??
                item['dentistName'] ??
                dentistUserMap['name'] ??
                dentistMap['name'] ??
                matchedDoc?.name ??
                '')
            .toString()
            .trim();
        String? assignedDocName;
        if (rawDocName.isNotEmpty && rawDocName != 'null') {
          assignedDocName = (rawDocName.toLowerCase().startsWith('dr.') ||
                  rawDocName.toLowerCase().startsWith('dr '))
              ? rawDocName
              : 'Dr. $rawDocName';
        }

        final String resolvedSpecialty = (selectedDocMap['specialty'] ??
                item['doctor_specialty'] ??
                dentistMap['speciality'] ??
                dentistMap['specialty'] ??
                matchedDoc?.specialty ??
                '')
            .toString()
            .trim();

        final clinicObj = item['clinic'] is Map
            ? Map<String, dynamic>.from(item['clinic'])
            : <String, dynamic>{};
        final itemClinicId = (item['clinic_id'] ??
                item['clinicId'] ??
                clinicObj['id'] ??
                '')
            .toString()
            .trim();
        final clinic = (selectedDocMap['clinicName'] ??
                clinicObj['clinic_name'] ??
                clinicObj['name'] ??
                dentistClinicMap['clinic_name'] ??
                dentistClinicMap['name'] ??
                item['clinic_name'] ??
                item['clinicName'] ??
                matchedDoc?.clinicName ??
                '')
            .toString()
            .trim();

        final parsedClinicPhone = (item['clinicPhoneFormatted'] ??
                item['clinic_phone'] ??
                item['clinic_contact_number'] ??
                clinicObj['phone'] ??
                selectedDocMap['clinicPhoneFormatted'] ??
                selectedDocMap['clinicPhone'] ??
                dentistMap['clinicPhoneFormatted'] ??
                dentistMap['clinicPhone'] ??
                dentistClinicMap['phone'] ??
                (matchedDoc != null && matchedDoc.hasClinicContact
                    ? matchedDoc.formattedClinicContact
                    : ''))
            .toString()
            .trim();

        final treatment =
            (item['treatment'] ?? 'Medical Consultation').toString().trim();
        final slot = item['time_slot'] ?? item['timeSlot'];
        final rawDate = (item['date'] ??
                item['appointment_date'] ??
                item['appointmentDate'])
            ?.toString();
        final statusStr = (item['status'] ?? 'PENDING').toString();
        final rawCreatedAt =
            (item['booking_created_at'] ?? item['created_at'])?.toString();
        final parsedCreatedAt =
            rawCreatedAt != null ? DateTime.tryParse(rawCreatedAt) : null;

        final String referralSource =
            (item['referral_source'] ?? '').toString().trim();
        final String effectiveNotes = referralSource.isNotEmpty
            ? 'Referral Source: $referralSource'
            : (item['referral_id'] != null
                ? 'Referral Consultation'
                : 'Consultation record');
        final String effectiveDesc = referralSource.isNotEmpty
            ? 'Referred by $referralSource'
            : 'Scheduled medical consultation';

        final normalizedRawDate = (rawDate ?? '').split('T').first.trim();
        final existingIndex = _requests.indexWhere((r) {
          if (r.id == reqId) return true;
          final rIsSynthetic =
              r.id.startsWith('PR-') || r.id.startsWith('REQ-');
          if (!rIsSynthetic) return false;
          final rDateNorm = (r.confirmedDate ?? '').split('T').first.trim();
          final dateMatches = normalizedRawDate.isEmpty ||
              rDateNorm.isEmpty ||
              rDateNorm == normalizedRawDate;
          final docMatches = itemDentistId == null ||
              itemDentistId.isEmpty ||
              r.assignedDoctorId == null ||
              r.assignedDoctorId!.isEmpty ||
              r.assignedDoctorId == itemDentistId;
          return itemPatientId != null &&
              itemPatientId.isNotEmpty &&
              r.patientId != null &&
              r.patientId == itemPatientId &&
              r.problemCategory.trim().toLowerCase() ==
                  treatment.toLowerCase() &&
              r.confirmedTimeSlot == slot?.toString() &&
              dateMatches &&
              docMatches;
        });

        final String? parsedMode =
            (item['consultationMode'] ?? item['consultation_type'])
                ?.toString()
                .trim();
        final String? parsedEndTime =
            (item['scheduledEndTime'] ?? item['scheduled_end_time'])
                ?.toString()
                .trim();
        final String? parsedBufEnd =
            (item['bufferEndTime'] ?? item['buffer_end_time'])
                ?.toString()
                .trim();
        final int? parsedDurMins = int.tryParse(
            (item['durationMinutes'] ?? item['duration_minutes'] ?? '')
                .toString());
        final int? parsedBufMins = int.tryParse(
            (item['bufferMinutes'] ?? item['buffer_minutes'] ?? '').toString());
        final String? parsedActStart =
            (item['actualStartAt'] ?? item['actual_start_at'])?.toString();
        final String? parsedActEnd =
            (item['actualEndAt'] ?? item['actual_end_at'])?.toString();
        final int parsedDelayMins = int.tryParse(
                (item['delayMinutes'] ?? item['delay_minutes'] ?? '0')
                    .toString()) ??
            0;
        final String? parsedEstStart =
            (item['estimatedStartTime'] ?? item['estimated_start_time'])
                ?.toString();
        final reschedReqMap = item['reschedule_request'] is Map
            ? item['reschedule_request'] as Map
            : const {};
        final String? parsedReschedStatus = reschedReqMap['status']?.toString();
        final String? parsedReschedDate =
            reschedReqMap['requestedDate']?.toString();
        final String? parsedReschedSlot =
            reschedReqMap['requestedTimeSlot']?.toString();
        final String? parsedReschedReason = reschedReqMap['reason']?.toString();
        final String? parsedDelayChoice =
            item['patient_delay_choice']?.toString();

        if (existingIndex != -1) {
          if (pName != 'Patient Consultation' && pName != 'Patient') {
            _requests[existingIndex].patientName = pName;
          }
          if (pPhone.isNotEmpty) {
            _requests[existingIndex].patientPhone = pPhone;
          }
          if (pLanguages.isNotEmpty ||
              patientObj.containsKey('languages') ||
              item.containsKey('patient_languages')) {
            _requests[existingIndex].patientLanguages = pLanguages;
          }
          if (slot != null &&
              slot.toString().isNotEmpty &&
              slot.toString() != 'Pending Review') {
            _requests[existingIndex].confirmedTimeSlot = slot.toString();
          }
          if (rawDate != null && rawDate.isNotEmpty) {
            _requests[existingIndex].confirmedDate = rawDate;
          }
          if (assignedDocName != null &&
              assignedDocName.isNotEmpty &&
              assignedDocName != 'null') {
            _requests[existingIndex].assignedDoctorName = assignedDocName;
          }
          if (resolvedSpecialty.isNotEmpty) {
            _requests[existingIndex].assignedDoctorSpecialty =
                resolvedSpecialty;
          }
          if (itemDentistId != null && itemDentistId.isNotEmpty) {
            _requests[existingIndex].assignedDoctorId = itemDentistId;
          }
          _requests[existingIndex].status = statusStr;
          if (clinic.isNotEmpty) {
            _requests[existingIndex].assignedDoctorClinic = clinic;
          }
          if (itemClinicId.isNotEmpty) {
            _requests[existingIndex].clinicId = itemClinicId;
          }
          if (parsedClinicPhone.isNotEmpty &&
              parsedClinicPhone.toLowerCase() != 'null') {
            _requests[existingIndex].clinicPhone = parsedClinicPhone;
          }
          if (parsedMode != null && parsedMode.isNotEmpty) {
            _requests[existingIndex].consultationMode = parsedMode;
          }
          if (parsedEndTime != null && parsedEndTime.isNotEmpty) {
            _requests[existingIndex].scheduledEndTime = parsedEndTime;
          }
          if (parsedBufEnd != null && parsedBufEnd.isNotEmpty) {
            _requests[existingIndex].bufferEndTime = parsedBufEnd;
          }
          if (parsedDurMins != null) {
            _requests[existingIndex].durationMinutes = parsedDurMins;
          }
          if (parsedBufMins != null) {
            _requests[existingIndex].bufferMinutes = parsedBufMins;
          }
          if (parsedActStart != null) {
            _requests[existingIndex].actualStartAt = parsedActStart;
          }
          if (parsedActEnd != null) {
            _requests[existingIndex].actualEndAt = parsedActEnd;
          }
          _requests[existingIndex].delayMinutes = parsedDelayMins;
          _requests[existingIndex].estimatedStartTime = parsedEstStart;
          _requests[existingIndex].rescheduleRequestStatus =
              parsedReschedStatus;
          _requests[existingIndex].rescheduleRequestedDate = parsedReschedDate;
          _requests[existingIndex].rescheduleRequestedSlot = parsedReschedSlot;
          _requests[existingIndex].rescheduleRequestReason =
              parsedReschedReason;
          _requests[existingIndex].patientDelayChoice = parsedDelayChoice;
        } else {
          _requests.add(
            PatientConsultationRequest(
              id: reqId,
              patientId: itemPatientId,
              patientName: pName,
              patientPhone: pPhone,
              patientLanguages: pLanguages,
              problemCategory: treatment,
              problemDescription: effectiveDesc,
              severity: 'Moderate',
              submittedAt: parsedCreatedAt ?? DateTime.now(),
              status: statusStr,
              assignedDoctorId: itemDentistId ?? dId,
              assignedDoctorName: assignedDocName,
              assignedDoctorSpecialty: resolvedSpecialty.isNotEmpty
                  ? resolvedSpecialty
                  : 'General Dentistry',
              assignedDoctorClinic:
                  clinic.isNotEmpty ? clinic : 'GS HEALTH Practice',
              clinicId: itemClinicId.isNotEmpty ? itemClinicId : null,
              clinicPhone: (parsedClinicPhone.isNotEmpty &&
                      parsedClinicPhone.toLowerCase() != 'null')
                  ? parsedClinicPhone
                  : null,
              confirmedTimeSlot: slot?.toString(),
              confirmedDate: rawDate,
              city: pCity,
              pincode: pPincode,
              adminNotes: effectiveNotes,
              whatsappNotificationSent: true,
              consultationMode: parsedMode,
              scheduledEndTime: parsedEndTime,
              bufferEndTime: parsedBufEnd,
              durationMinutes: parsedDurMins,
              bufferMinutes: parsedBufMins,
              actualStartAt: parsedActStart,
              actualEndAt: parsedActEnd,
              delayMinutes: parsedDelayMins,
              estimatedStartTime: parsedEstStart,
              rescheduleRequestStatus: parsedReschedStatus,
              rescheduleRequestedDate: parsedReschedDate,
              rescheduleRequestedSlot: parsedReschedSlot,
              rescheduleRequestReason: parsedReschedReason,
              patientDelayChoice: parsedDelayChoice,
            ),
          );
        }
      }

      // Final deduplication pass to ensure 0 duplicate cards exist in memory
      final Map<String, PatientConsultationRequest> deduplicated = {};
      for (final r in _requests) {
        final pKey = (r.patientId != null &&
                r.patientId!.isNotEmpty &&
                !r.patientId!.startsWith('USR-'))
            ? r.patientId!.trim().toLowerCase()
            : (r.patientName.isNotEmpty &&
                    r.patientName.toLowerCase() != 'patient' &&
                    r.patientName != 'Patient Consultation'
                ? r.patientName.trim().toLowerCase()
                : '');
        final catKey = r.problemCategory.trim().toLowerCase();
        final isRealUuid = r.id.isNotEmpty &&
            !r.id.startsWith('PR-') &&
            !r.id.startsWith('REQ-');
        final key = isRealUuid
            ? r.id
            : ((pKey.isNotEmpty && catKey.isNotEmpty)
                ? '${pKey}_${catKey}_${r.confirmedTimeSlot ?? ''}_${r.confirmedDate ?? ''}'
                : r.id);

        if (!deduplicated.containsKey(key)) {
          deduplicated[key] = r;
        } else {
          final existing = deduplicated[key]!;
          final hasRealUuid = r.id.isNotEmpty &&
              !r.id.startsWith('PR-') &&
              !r.id.startsWith('REQ-');
          final hasAssignedDoctor = (r.assignedDoctorName != null &&
              r.assignedDoctorName!.isNotEmpty &&
              r.assignedDoctorName != 'null');
          final isConfirmed = (r.status == 'Confirmed' ||
              r.status == 'Accepted' ||
              r.status == 'Doctor Assigned');

          deduplicated[key] = PatientConsultationRequest(
            id: hasRealUuid ? r.id : existing.id,
            patientId: (r.patientId != null && r.patientId!.isNotEmpty)
                ? r.patientId
                : existing.patientId,
            patientName: (r.patientName.isNotEmpty &&
                    r.patientName != 'Patient' &&
                    r.patientName != 'Patient Consultation')
                ? r.patientName
                : existing.patientName,
            patientPhone: r.patientPhone.isNotEmpty
                ? r.patientPhone
                : existing.patientPhone,
            problemCategory: r.problemCategory.isNotEmpty
                ? r.problemCategory
                : existing.problemCategory,
            problemDescription: (r.problemDescription.isNotEmpty &&
                    r.problemDescription != 'Scheduled dental consultation' &&
                    r.problemDescription != 'Scheduled medical consultation')
                ? r.problemDescription
                : existing.problemDescription,
            symptoms: r.symptoms.isNotEmpty ? r.symptoms : existing.symptoms,
            preferredLocation: r.preferredLocation.isNotEmpty
                ? r.preferredLocation
                : existing.preferredLocation,
            severity: r.severity.isNotEmpty ? r.severity : existing.severity,
            submittedAt: r.submittedAt,
            status: (isConfirmed || r.status.isNotEmpty)
                ? r.status
                : existing.status,
            adminNotes: (r.adminNotes != null && r.adminNotes!.isNotEmpty)
                ? r.adminNotes
                : existing.adminNotes,
            assignedDoctorId:
                (r.assignedDoctorId != null && r.assignedDoctorId!.isNotEmpty)
                    ? r.assignedDoctorId
                    : existing.assignedDoctorId,
            assignedDoctorName: hasAssignedDoctor
                ? r.assignedDoctorName
                : existing.assignedDoctorName,
            assignedDoctorSpecialty: (r.assignedDoctorSpecialty != null &&
                    r.assignedDoctorSpecialty!.isNotEmpty)
                ? r.assignedDoctorSpecialty
                : existing.assignedDoctorSpecialty,
            assignedDoctorClinic: (r.assignedDoctorClinic != null &&
                    r.assignedDoctorClinic!.isNotEmpty)
                ? r.assignedDoctorClinic
                : existing.assignedDoctorClinic,
            confirmedTimeSlot:
                (r.confirmedTimeSlot != null && r.confirmedTimeSlot!.isNotEmpty)
                    ? r.confirmedTimeSlot
                    : existing.confirmedTimeSlot,
            confirmedDate:
                (r.confirmedDate != null && r.confirmedDate!.isNotEmpty)
                    ? r.confirmedDate
                    : existing.confirmedDate,
            clinicPhone: (r.clinicPhone != null && r.clinicPhone!.isNotEmpty)
                ? r.clinicPhone
                : existing.clinicPhone,
            assignedDoctorFee:
                (r.assignedDoctorFee != null && r.assignedDoctorFee!.isNotEmpty)
                    ? r.assignedDoctorFee
                    : existing.assignedDoctorFee,
            patientLanguages: r.patientLanguages.isNotEmpty
                ? r.patientLanguages
                : existing.patientLanguages,
            city: r.city.isNotEmpty ? r.city : existing.city,
            pincode: r.pincode.isNotEmpty ? r.pincode : existing.pincode,
            state: r.state.isNotEmpty ? r.state : existing.state,
            district: r.district.isNotEmpty ? r.district : existing.district,
            districtId: (r.districtId != null && r.districtId!.isNotEmpty)
                ? r.districtId
                : existing.districtId,
            latitude: r.latitude ?? existing.latitude,
            longitude: r.longitude ?? existing.longitude,
            consultationMode:
                (r.consultationMode != null && r.consultationMode!.isNotEmpty)
                    ? r.consultationMode
                    : existing.consultationMode,
            scheduledEndTime:
                (r.scheduledEndTime != null && r.scheduledEndTime!.isNotEmpty)
                    ? r.scheduledEndTime
                    : existing.scheduledEndTime,
            bufferEndTime:
                (r.bufferEndTime != null && r.bufferEndTime!.isNotEmpty)
                    ? r.bufferEndTime
                    : existing.bufferEndTime,
            durationMinutes: r.durationMinutes ?? existing.durationMinutes,
            bufferMinutes: r.bufferMinutes ?? existing.bufferMinutes,
            actualStartAt:
                (r.actualStartAt != null && r.actualStartAt!.isNotEmpty)
                    ? r.actualStartAt
                    : existing.actualStartAt,
            actualEndAt: (r.actualEndAt != null && r.actualEndAt!.isNotEmpty)
                ? r.actualEndAt
                : existing.actualEndAt,
            delayMinutes:
                r.delayMinutes > 0 ? r.delayMinutes : existing.delayMinutes,
            estimatedStartTime: (r.estimatedStartTime != null &&
                    r.estimatedStartTime!.isNotEmpty)
                ? r.estimatedStartTime
                : existing.estimatedStartTime,
            rescheduleRequestStatus: (r.rescheduleRequestStatus != null &&
                    r.rescheduleRequestStatus!.isNotEmpty)
                ? r.rescheduleRequestStatus
                : existing.rescheduleRequestStatus,
            rescheduleRequestedDate: (r.rescheduleRequestedDate != null &&
                    r.rescheduleRequestedDate!.isNotEmpty)
                ? r.rescheduleRequestedDate
                : existing.rescheduleRequestedDate,
            rescheduleRequestedSlot: (r.rescheduleRequestedSlot != null &&
                    r.rescheduleRequestedSlot!.isNotEmpty)
                ? r.rescheduleRequestedSlot
                : existing.rescheduleRequestedSlot,
            rescheduleRequestReason: (r.rescheduleRequestReason != null &&
                    r.rescheduleRequestReason!.isNotEmpty)
                ? r.rescheduleRequestReason
                : existing.rescheduleRequestReason,
            patientDelayChoice: (r.patientDelayChoice != null &&
                    r.patientDelayChoice!.isNotEmpty)
                ? r.patientDelayChoice
                : existing.patientDelayChoice,
          );
        }
      }
      _requests.clear();
      _requests.addAll(deduplicated.values);

      _saveToStorage();
      notifyListeners();
    } catch (e) {
      if (_isDentistMode && seq == _appointmentsSyncSeq) {
        _isSyncingDoctorActivity = false;
        _doctorActivitySyncError =
            'Unable to refresh recent patient activity. Showing last synced records.';
        notifyListeners();
      }
      debugPrint('Sync appointments error: $e');
    }
  }

  /// Book a new appointment directly with selected doctor & time slot (supports mandatory lockId & releasedSlotId)
  Future<Map<String, dynamic>> bookAppointment({
    required String dentistId,
    String clinicId = '',
    String requestId = '',
    required String date,
    required String timeSlot,
    required String treatment,
    String consultationMode = '',
    String symptoms = '',
    String? lockId,
    String? releasedSlotId,
    bool requireLock = false,
  }) async {
    final cleanDate = date.contains('T') ? date.split('T').first : date.trim();
    final cleanSlot = timeSlot.trim();
    if (dentistId.trim().isEmpty || cleanDate.isEmpty || cleanSlot.isEmpty) {
      return {
        'success': false,
        'message': 'Please select an available date and time slot.',
      };
    }

    final parsedDate = DateTime.tryParse(cleanDate);
    if (releasedSlotId == null &&
        parsedDate != null &&
        !BookingRulesConfig.isSlotBookableForDate(parsedDate, cleanSlot)) {
      return {
        'success': false,
        'message':
            'Appointments must be booked at least ${BookingRulesConfig.minAdvanceBookingMinutes} minutes in advance and cannot use past slots.',
      };
    }

    final matchedDoc = _allDoctors.firstWhere(
      (d) =>
          d.id == dentistId || (d.userId.isNotEmpty && d.userId == dentistId),
      orElse: () => DoctorModel(
        id: dentistId,
        name: '',
        specialty: '',
        qualification: '',
        experienceYears: 0,
        rating: 0,
        reviewCount: 0,
        clinicName: '',
        phone: '',
        email: '',
        status: '',
        nextAvailableSlots: const [],
        consultationFee: '',
      ),
    );

    // Prevent double booking (including duration + buffer overlap across Online/In-Person) in local state before submitting
    final reqMode = consultationMode.trim().isNotEmpty
        ? BookingRulesConfig.normalizeConsultationType(consultationMode)
        : BookingRulesConfig.normalizeConsultationType(treatment);
    final reqStartMin = BookingRulesConfig.parseSlotToMinutes(cleanSlot);
    final reqOccupiedMin = BookingRulesConfig.durationForType(reqMode) +
        BookingRulesConfig.bufferForType(reqMode);

    final alreadyBooked = _requests.any((req) {
      final matchesDoc = req.assignedDoctorId == dentistId ||
          (matchedDoc.id.isNotEmpty && req.assignedDoctorId == matchedDoc.id) ||
          (matchedDoc.userId.isNotEmpty &&
              req.assignedDoctorId == matchedDoc.userId) ||
          (matchedDoc.name.isNotEmpty &&
              req.assignedDoctorName == matchedDoc.name);
      if (!matchesDoc) return false;
      final s = req.status.toUpperCase();
      if (s == 'CANCELLED' ||
          s == 'REJECTED' ||
          s == 'NO_SHOW' ||
          s == 'COMPLETED') {
        return false;
      }
      final rDate = req.confirmedDate?.split('T').first ??
          req.submittedAt.toIso8601String().split('T').first;
      if (rDate != cleanDate) return false;
      final existingSlot = (req.confirmedTimeSlot ?? '').trim();
      if (existingSlot.toLowerCase() == cleanSlot.toLowerCase()) return true;
      final exStartMin = BookingRulesConfig.parseClockSlotMinutes(existingSlot);
      if (reqStartMin != null && exStartMin != null) {
        final exMode = BookingRulesConfig.normalizeConsultationMode(
            req.consultationMode ?? req.problemCategory);
        final exDur =
            req.durationMinutes ?? BookingRulesConfig.durationForMode(exMode);
        final exBuf =
            req.bufferMinutes ?? BookingRulesConfig.bufferForMode(exMode);
        final exDelay = req.delayMinutes;
        final exOccupied = exDur + exBuf + exDelay;
        return BookingRulesConfig.intervalsOverlap(
          reqStartMin,
          reqStartMin + reqOccupiedMin,
          exStartMin,
          exStartMin + exOccupied,
        );
      }
      return false;
    });

    final normModeForCache =
        BookingRulesConfig.normalizeConsultationMode(reqMode);
    final availCacheKey = '${dentistId}_${cleanDate}_$normModeForCache';
    final cachedAvail =
        _availabilityCache[availCacheKey] ?? _availabilityCache['${dentistId}_$cleanDate'];
    if (alreadyBooked ||
        (cachedAvail != null &&
            (cachedAvail.isBlocked ||
                cachedAvail.bookedSlots
                    .any((b) => b.toLowerCase() == cleanSlot.toLowerCase()) ||
                cachedAvail.blockedSlots.any(
                  (b) =>
                      (b['startTime'] ?? b['slot'] ?? '')
                          .toString()
                          .toLowerCase() ==
                      cleanSlot.toLowerCase(),
                )))) {
      return {
        'success': false,
        'message':
            'The selected time slot ($cleanSlot) is no longer available. Please choose another slot.',
      };
    }

    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    String effectiveClinicId = clinicId.trim();
    if (effectiveClinicId.isEmpty && matchedDoc.clinicId.trim().isNotEmpty) {
      effectiveClinicId = matchedDoc.clinicId.trim();
    }
    if (effectiveClinicId.isEmpty && matchedDoc.clinicName.trim().isNotEmpty) {
      final docClinicLower = matchedDoc.clinicName.trim().toLowerCase();
      final matchedClinic = _allClinics
          .where((c) => c.clinicName.trim().toLowerCase() == docClinicLower)
          .firstOrNull;
      if (matchedClinic != null && matchedClinic.id.isNotEmpty) {
        effectiveClinicId = matchedClinic.id;
      }
    }
    final normalizedMode = consultationMode.trim();
    final effectiveTreatment = (normalizedMode.isNotEmpty &&
            !treatment.toLowerCase().contains('online') &&
            !treatment.toLowerCase().contains('in-person'))
        ? '${normalizedMode.toLowerCase().contains('online') ? 'Online' : 'In-Person'} - ${treatment.trim()}'
        : treatment.trim();

    final res = await _api.createAppointment(
      patientId: pId,
      dentistId: dentistId,
      clinicId: effectiveClinicId,
      requestId: requestId.trim().isNotEmpty ? requestId.trim() : null,
      date: cleanDate,
      timeSlot: cleanSlot,
      treatment: effectiveTreatment,
      consultationMode: reqMode,
      lockId: lockId,
      releasedSlotId: releasedSlotId,
      requireLock: requireLock,
    );

    if (res['success'] != true) {
      return res;
    }

    // Record appointment in local _requests and update availability cache ONLY after backend confirms
    final apptMap = res['appointment'] is Map
        ? Map<String, dynamic>.from(res['appointment'])
        : <String, dynamic>{};
    final apptId = (apptMap['id'] ?? apptMap['_id'] ?? '').toString().trim();
    if (apptId.isEmpty) {
      return {
        'success': false,
        'message': 'Booking response was missing a confirmed appointment ID.',
      };
    }
    _syncedAppointmentIds.add(apptId);
    final rawReturnedStatus =
        (apptMap['status'] ?? res['status'] ?? 'PENDING').toString().trim();
    final returnedUpper = rawReturnedStatus.toUpperCase();
    final displayStatus = returnedUpper == 'CONFIRMED'
        ? 'Confirmed'
        : (returnedUpper == 'PENDING' ? 'Pending' : rawReturnedStatus);
    final pName = currentPatient.name.trim().isNotEmpty
        ? currentPatient.name.trim()
        : 'Patient';
    final resolvedDur = int.tryParse('${apptMap['durationMinutes'] ?? ''}') ??
        BookingRulesConfig.durationForType(reqMode);
    final resolvedBuf = int.tryParse('${apptMap['bufferMinutes'] ?? ''}') ??
        BookingRulesConfig.bufferForType(reqMode);
    final resolvedEnd = (apptMap['scheduledEndTime'] ?? '')
            .toString()
            .trim()
            .isNotEmpty
        ? apptMap['scheduledEndTime'].toString()
        : (reqStartMin != null
            ? BookingRulesConfig.formatMinutesToSlot(reqStartMin + resolvedDur)
            : null);
    final resolvedBufEnd =
        (apptMap['bufferEndTime'] ?? '').toString().trim().isNotEmpty
            ? apptMap['bufferEndTime'].toString()
            : (reqStartMin != null
                ? BookingRulesConfig.formatMinutesToSlot(
                    reqStartMin + resolvedDur + resolvedBuf)
                : null);

    final existingIdx = _requests.indexWhere((r) => r.id == apptId);
    final newReq = PatientConsultationRequest(
      id: apptId,
      patientId: pId.isNotEmpty ? pId : null,
      patientName: pName,
      patientPhone: currentPatient.phone,
      problemCategory: effectiveTreatment.isNotEmpty
          ? effectiveTreatment
          : 'Medical Consultation',
      problemDescription: symptoms.trim().isNotEmpty
          ? symptoms.trim()
          : 'Scheduled medical consultation',
      symptoms: symptoms.trim(),
      severity: 'Moderate',
      submittedAt: DateTime.now(),
      status: displayStatus,
      assignedDoctorId: matchedDoc.id.isNotEmpty ? matchedDoc.id : dentistId,
      assignedDoctorName: matchedDoc.name.isNotEmpty ? matchedDoc.name : null,
      assignedDoctorSpecialty: matchedDoc.specialty.isNotEmpty
          ? matchedDoc.specialty
          : 'Medical Specialist',
      assignedDoctorClinic: matchedDoc.clinicName.isNotEmpty
          ? matchedDoc.clinicName
          : (effectiveClinicId.isNotEmpty ? effectiveClinicId : null),
      assignedDoctorPhone: matchedDoc.phone,
      assignedDoctorFee: matchedDoc.consultationFee,
      confirmedDate: cleanDate,
      confirmedTimeSlot: cleanSlot,
      consultationMode: reqMode,
      durationMinutes: resolvedDur,
      bufferMinutes: resolvedBuf,
      scheduledEndTime: resolvedEnd,
      bufferEndTime: resolvedBufEnd,
      city: currentPatient.city.isNotEmpty
          ? currentPatient.city
          : matchedDoc.city,
      pincode: currentPatient.pincode.isNotEmpty
          ? currentPatient.pincode
          : matchedDoc.pincode,
      state: currentPatient.state.isNotEmpty
          ? currentPatient.state
          : matchedDoc.state,
      whatsappNotificationSent: true,
    );

    if (existingIdx != -1) {
      _requests[existingIdx] = newReq;
    } else {
      _requests.insert(0, newReq);
    }

    if (cachedAvail != null) {
      final updatedBooked = List<String>.from(cachedAvail.bookedSlots);
      if (!updatedBooked
          .any((b) => b.toLowerCase() == cleanSlot.toLowerCase())) {
        updatedBooked.add(cleanSlot);
      }
      final updatedAvailable = cachedAvail.allSlots
          .where((s) =>
              !updatedBooked.any((b) => b.toLowerCase() == s.toLowerCase()))
          .toList();
      _availabilityCache[availCacheKey] = cachedAvail.copyWith(
        bookedSlots: updatedBooked,
        availableSlots: updatedAvailable,
      );
    }
    final otherModeForCache =
        normModeForCache == 'Online' ? 'In-Person' : 'Online';
    _availabilityCache.remove('${dentistId}_${cleanDate}_$otherModeForCache');
    _availabilityCache.remove('${dentistId}_$cleanDate');

    await syncAppointmentsFromApi();
    _saveToStorage();
    notifyListeners();
    return {
      'success': true,
      'message': res['message'] ?? 'Appointment booked successfully.',
      'appointment': apptMap,
    };
  }

  /// Reschedule an existing appointment
  Future<Map<String, dynamic>> rescheduleAppointment({
    required String appointmentId,
    required String date,
    required String timeSlot,
  }) async {
    final res = await _api.rescheduleAppointment(
      appointmentId: appointmentId,
      date: date,
      timeSlot: timeSlot,
    );
    if (res['success'] == true) {
      await syncAppointmentsFromApi();
      notifyListeners();
    }
    return res;
  }

  /// Cancel an existing appointment
  Future<Map<String, dynamic>> cancelAppointment(String appointmentId) async {
    final res = await _api.cancelAppointment(appointmentId);
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    if (idx != -1) {
      _requests[idx].status = 'CANCELLED';
    }
    final assignedIdx = _dentistAssignedRequests.indexWhere((r) => r.id == appointmentId);
    if (assignedIdx != -1) {
      _dentistAssignedRequests[assignedIdx].status = 'CANCELLED';
    }
    await _saveToStorage();
    await syncAppointmentsFromApi();
    notifyListeners();
    return {
      'success': true,
      'message': res['message'] ?? 'Appointment cancelled successfully.',
    };
  }

  /// Doctor / Clinic / Admin: Delete (soft-delete / status-based cancellation) an appointment
  /// using `DELETE /appointments/:id`, preserving consultation history and releasing the slot.
  Future<Map<String, dynamic>> deleteAppointment(String appointmentId) async {
    final res = await _api.deleteAppointment(appointmentId);
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    if (idx != -1) {
      _requests[idx].status = 'CANCELLED';
    }
    final assignedIdx = _dentistAssignedRequests.indexWhere((r) => r.id == appointmentId);
    if (assignedIdx != -1) {
      _dentistAssignedRequests[assignedIdx].status = 'CANCELLED';
    }
    await _saveToStorage();
    await syncAppointmentsFromApi();
    notifyListeners();
    return {
      'success': true,
      'message': 'Appointment deleted successfully.',
    };
  }

  /// Doctor/Admin: Start consultation lifecycle -> marks IN_PROGRESS & Busy – Online/In-Person Consultation
  Future<Map<String, dynamic>> startConsultation(String appointmentId) async {
    final res = await _api.startConsultation(appointmentId);
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    final nowIso = DateTime.now().toIso8601String();
    if (idx != -1) {
      _requests[idx].status = 'IN_PROGRESS';
      _requests[idx].actualStartAt = nowIso;
      final mode = _requests[idx].displayConsultationMode;
      final busyStatus = mode == 'Online'
          ? 'Busy – Online Consultation'
          : 'Busy – In-Person Consultation';
      _applyLocalDoctorPresenceOverride(busyStatus, isAvailable: true);
      await _saveToStorage();
    }
    await syncAppointmentsFromApi();
    await syncDoctorsFromApi(includeUnavailable: true);
    notifyListeners();
    return res;
  }

  /// Doctor/Admin: Complete consultation lifecycle -> marks COMPLETED only after backend confirms
  Future<Map<String, dynamic>> completeConsultationLifecycle(
      String appointmentId) async {
    final localIdx = _requests.indexWhere((r) => r.id == appointmentId);
    if (localIdx != -1) {
      final check = BookingRulesConfig.validateCanMarkCompleted(
        rawDate: _requests[localIdx].confirmedDate,
        rawTime: _requests[localIdx].confirmedTimeSlot,
      );
      if (!check.allowed) {
        return {
          'success': false,
          'code': check.code,
          'message': check.message,
        };
      }
    }
    final res = await _api.completeConsultation(appointmentId: appointmentId);
    if (res['success'] == true) {
      final idx = _requests.indexWhere((r) => r.id == appointmentId);
      final returnedAppt = res['appointment'] is Map
          ? Map<String, dynamic>.from(res['appointment'] as Map)
          : null;
      final completedAt = (returnedAppt?['actual_end_at'] ??
              returnedAppt?['actualEndAt'] ??
              DateTime.now().toIso8601String())
          .toString();
      if (idx != -1) {
        _requests[idx].status = 'COMPLETED';
        _requests[idx].actualEndAt = completedAt;
        _requests[idx].delayMinutes = 0;
        _applyLocalDoctorPresenceOverride('Available', isAvailable: true);
        await _saveToStorage();
      }
      await syncAppointmentsFromApi();
      await syncDoctorsFromApi(includeUnavailable: true);
      await syncProblemRequestsFromApi();
      notifyListeners();
      return res;
    }
    return res;
  }

  /// Doctor/Admin: Mark consultation delayed -> notifies next patient & Admin without altering confirmed bookings
  Future<Map<String, dynamic>> markConsultationDelayed(String appointmentId,
      {int delayMinutes = 15}) async {
    final res = await _api.markConsultationDelayed(appointmentId,
        delayMinutes: delayMinutes);
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    if (idx != -1) {
      _requests[idx].status = 'DELAYED';
      _requests[idx].delayMinutes = delayMinutes;
      _applyLocalDoctorPresenceOverride('Delayed', isAvailable: true);
      // Cascade local ETA update to next queued patient on same doctor & date without cancelling it
      final cur = _requests[idx];
      final curStart =
          BookingRulesConfig.parseClockSlotMinutes(cur.confirmedTimeSlot ?? '');
      final curDate = (cur.confirmedDate ?? '').split('T').first;
      if (curStart != null) {
        final nextList = _requests.where((r) {
          if (r.id == cur.id) return false;
          final st = r.status.toUpperCase();
          if (st == 'CANCELLED' ||
              st == 'REJECTED' ||
              st == 'COMPLETED' ||
              st == 'NO_SHOW') {
            return false;
          }
          final rDate = (r.confirmedDate ?? '').split('T').first;
          final rStart = BookingRulesConfig.parseClockSlotMinutes(
              r.confirmedTimeSlot ?? '');
          return r.assignedDoctorId == cur.assignedDoctorId &&
              rDate == curDate &&
              rStart != null &&
              rStart > curStart;
        }).toList()
          ..sort((a, b) => (BookingRulesConfig.parseClockSlotMinutes(
                      a.confirmedTimeSlot ?? '') ??
                  9999)
              .compareTo(BookingRulesConfig.parseClockSlotMinutes(
                      b.confirmedTimeSlot ?? '') ??
                  9999));
        if (nextList.isNotEmpty) {
          final nextAppt = nextList.first;
          final nextStart = BookingRulesConfig.parseClockSlotMinutes(
              nextAppt.confirmedTimeSlot ?? '')!;
          nextAppt.delayMinutes = delayMinutes;
          nextAppt.estimatedStartTime =
              BookingRulesConfig.minutesToClockSlot(nextStart + delayMinutes);
        }
      }
      await _saveToStorage();
    }
    await syncAppointmentsFromApi();
    await syncDoctorsFromApi(includeUnavailable: true);
    notifyListeners();
    return res;
  }

  /// Doctor/Admin: Mark patient no-show and release slot
  Future<Map<String, dynamic>> markPatientNoShow(String appointmentId) async {
    final res = await _api.markPatientNoShow(appointmentId);
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    if (idx != -1) {
      _requests[idx].status = 'NO_SHOW';
      _requests[idx].delayMinutes = 0;
      _applyLocalDoctorPresenceOverride('Available', isAvailable: true);
      await _saveToStorage();
    }
    await syncAppointmentsFromApi();
    await syncDoctorsFromApi(includeUnavailable: true);
    notifyListeners();
    return res;
  }

  /// Patient: Submit response to doctor running late (WAIT, REQUEST_RESCHEDULE, SWITCH_DOCTOR)
  Future<Map<String, dynamic>> submitPatientDelayResponse({
    required String appointmentId,
    required String action,
    String? requestedDate,
    String? requestedTimeSlot,
    String? reason,
  }) async {
    final res = await _api.submitPatientDelayResponse(
      appointmentId: appointmentId,
      action: action,
      requestedDate: requestedDate,
      requestedTimeSlot: requestedTimeSlot,
      reason: reason,
    );
    if (res['success'] != true) {
      return res;
    }
    final idx = _requests.indexWhere((r) => r.id == appointmentId);
    if (idx != -1) {
      _requests[idx].patientDelayChoice = action.toUpperCase();
      if (action.toUpperCase() == 'REQUEST_RESCHEDULE') {
        _requests[idx].rescheduleRequestStatus = 'PENDING';
        _requests[idx].rescheduleRequestedDate = requestedDate;
        _requests[idx].rescheduleRequestedSlot = requestedTimeSlot;
        _requests[idx].rescheduleRequestReason =
            reason ?? 'Requested reschedule';
      }
      await _saveToStorage();
      notifyListeners();
    }
    return res;
  }

  void _applyLocalDoctorPresenceOverride(String statusText,
      {required bool isAvailable}) {
    if (currentDoctor != null) {
      currentDoctor =
          currentDoctor!.copyWith(status: statusText, onlineStatus: statusText);
      final idx = _allDoctors.indexWhere((d) => d.id == currentDoctor!.id);
      if (idx != -1) {
        _allDoctors[idx] = _allDoctors[idx]
            .copyWith(status: statusText, onlineStatus: statusText);
      }
    }
  }

  Future<Map<String, dynamic>> getSchedulingRules() =>
      _api.fetchSchedulingRules();

  Future<Map<String, dynamic>> updateSchedulingRules(
      Map<String, dynamic> rules) async {
    final res = await _api.updateSchedulingRules(rules);
    notifyListeners();
    return res;
  }

  Future<Map<String, dynamic>> getLiveSchedulingStatus({String? date}) =>
      _api.fetchLiveSchedulingStatus(date: date);

  Future<Map<String, dynamic>> blockDoctorTimeSlot({
    required String doctorId,
    required DateTime date,
    required String startTime,
    String? endTime,
    String reason = 'Blocked by Admin',
  }) async {
    final dateStr = _formatYmdLocal(date);
    final res = await _api.blockDoctorTimeSlot(
      dentistId: doctorId,
      date: dateStr,
      startTime: startTime,
      endTime: endTime,
      reason: reason,
    );
    _availabilityCache.remove('${doctorId}_$dateStr');
    notifyListeners();
    return res;
  }

  Future<Map<String, dynamic>> unblockDoctorTimeSlot({
    required String doctorId,
    required DateTime date,
    required String startTime,
  }) async {
    final dateStr = _formatYmdLocal(date);
    final res = await _api.unblockDoctorTimeSlot(
      dentistId: doctorId,
      date: dateStr,
      startTime: startTime,
    );
    _availabilityCache.remove('${doctorId}_$dateStr');
    notifyListeners();
    return res;
  }

  Future<void> _saveToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('dentaguru_patient_profile');
      if (currentPatient.id.trim().isNotEmpty) {
        await prefs.setString(
            'dentaguru_patient_profile_${currentPatient.id.trim()}',
            jsonEncode(currentPatient.toJson()));
      }
      if (currentPatient.email.isNotEmpty) {
        await prefs.setString(
            'dentaguru_patient_profile_${currentPatient.email.trim().toLowerCase()}',
            jsonEncode(currentPatient.toJson()));
      }
      await prefs.remove('dentaguru_current_doctor');
      if (currentDoctor != null) {
        if (currentDoctor!.email.isNotEmpty) {
          await prefs.setString(
              'dentaguru_current_doctor_${currentDoctor!.email.trim().toLowerCase()}',
              jsonEncode(currentDoctor!.toJson()));
        }
      }
      await prefs.setString('dentaguru_all_doctors',
          jsonEncode(_allDoctors.map((d) => d.toJson()).toList()));
      // Do NOT persist raw PHI (medical records, full patient directory, clinical requests) in unencrypted SharedPreferences;
      // always hydrate fresh from authenticated Express APIs and scrub any stale legacy disk cache.
      await prefs.remove('dentaguru_all_patients');
      await prefs.remove('dentaguru_medical_records');
      await prefs.remove('dentaguru_requests');
      await prefs.remove('dentaguru_dentist_assigned_requests');
      await prefs.setString('dentaguru_medical_specialties',
          jsonEncode(_specialties.map((s) => s.toJson()).toList()));
      await prefs.setString(
          'dentaguru_clinic_departments', jsonEncode(_clinicDepartments));

      // Persist My Favourite Doctors & Clinics strictly isolated per Patient ID (never write shared global keys)
      final pId = _resolveActivePatientId();
      if (pId.isNotEmpty && _myDoctorsOwnerPatientId == pId) {
        await prefs.setString(
            'dentaguru_my_doctor_ids_$pId', jsonEncode(_myDoctorIds.toList()));
      }
      if (pId.isNotEmpty && _myClinicsOwnerPatientId == pId) {
        await prefs.setString(
            'dentaguru_my_clinic_ids_$pId', jsonEncode(_myClinicIds.toList()));
      }
      await prefs.remove('dentaguru_my_doctor_ids');
      await prefs.remove('dentaguru_my_clinic_ids');

      if (_isSubAdminMode) {
        await prefs.setString(
            'dentaguru_sub_admin_session',
            jsonEncode({
              'isSubAdminMode': _isSubAdminMode,
              'id': _subAdminId,
              'name': _subAdminName,
              'email': _subAdminEmail,
              'phone': _subAdminPhone,
              'status': _subAdminStatus,
              'permissions': _subAdminPermissions.toList(),
              'assignedDistricts': _subAdminDistricts,
            }));
      } else {
        await prefs.remove('dentaguru_sub_admin_session');
      }

      await prefs.setString(
          'dentaguru_districts_cache', jsonEncode(_districts));

      // Persist in-app notifications (with read status) so read state survives app restart
      await prefs.setString(
        'dentaguru_app_notifications',
        jsonEncode(_appNotifications.take(200).map((n) => n.toJson()).toList()),
      );

      if (_isClinicMode) {
        await prefs.setString(
            'dentaguru_clinic_session',
            jsonEncode({
              'isClinicMode': _isClinicMode,
              'id': _authenticatedClinicId,
              'clinicName': _authenticatedClinicName,
              'location': _authenticatedClinicLocation,
              'phone': _authenticatedClinicPhone,
              'email': _authenticatedClinicEmail,
              'isFeatured': _authenticatedClinicIsFeatured,
              'featuredPlan': _authenticatedClinicFeaturedPlan,
              'coverImageUrl': _authenticatedClinicCoverUrl,
            }));
      } else {
        await prefs.remove('dentaguru_clinic_session');
      }
    } catch (e) {
      debugPrint('Error saving PatientProblemService state to storage: $e');
    }
  }

  Future<void> clearDoctorSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('dentaguru_current_doctor');
      if (currentDoctor != null && currentDoctor!.email.isNotEmpty) {
        await prefs.remove(
            'dentaguru_current_doctor_${currentDoctor!.email.trim().toLowerCase()}');
      }
      currentDoctor = null;
      _dentistAssignedRequests.clear();
      _doctorSharedRecords.clear();
      _doctorFavouriteDoctors.clear();
      _doctorFavouriteDoctorIds.clear();
      _doctorFavouriteDoctorsOwnerId = '';
      _doctorFavouriteClinicIds.clear();
      _doctorFavouriteClinicsOwnerId = '';
      _doctorFavouriteClinicsError = null;
      _lastDoctorFavouriteClinicActionError = null;
      _isDentistMode = false;
      notifyListeners();
    } catch (e) {
      debugPrint('Error clearing doctor session: $e');
    }
  }

  Future<void> clearAllData() async {
    try {
      _syncAllInFlight = null;
      _inFlightSyncs.clear();
      _syncedAppointmentIds.clear();
      _syncedProblemRequestIds.clear();
      _hasSyncedDoctorActivity = false;
      _isSyncingDoctorActivity = false;
      _doctorActivitySyncError = null;
      _isSyncingMyReferrals = false;
      _hasSyncedMyReferrals = false;
      _myReferralsSyncError = null;
      _appointmentsSyncSeq++;
      _dentistAssignedSyncSeq++;
      _problemReqsSyncSeq++;
      _isAdminMode = false;
      _isSubAdminMode = false;
      _subAdminDistricts.clear();
      _subAdminPermissions.clear();
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      currentPatient = PatientProfile();
      _myDoctorIds.clear();
      _myDoctorProfiles.clear();
      _myDoctorsOwnerPatientId = '';
      _myDoctorsMutationEpoch++;
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = '';
      _myClinicsMutationEpoch++;
      currentDoctor = null;
      _isDentistMode = false;
      _allDoctors.clear();
      _allPatients.clear();
      _doctorOwnedPatients.clear();
      _doctorOwnedPatientsOwnerId = '';
      _doctorFavouriteDoctors.clear();
      _doctorFavouriteDoctorIds.clear();
      _doctorFavouriteDoctorsOwnerId = '';
      _doctorFavouriteClinicIds.clear();
      _doctorFavouriteClinicsOwnerId = '';
      _clinicFavouriteDoctors.clear();
      _clinicFavouriteDoctorIds.clear();
      _clinicFavouriteDoctorsOwnerId = '';
      _clinicFavouriteDoctorsError = null;
      _lastClinicFavouriteDoctorActionError = null;
      _clinicFavouriteClinicIds.clear();
      _clinicFavouriteClinicsOwnerId = '';
      _clinicFavouriteClinicsError = null;
      _lastClinicFavouriteClinicActionError = null;
      _allClinics.clear();
      _requests.clear();
      _dentistAssignedRequests.clear();
      _myCreatedPatientReferrals.clear();
      _doctorReceivedPatientReferrals.clear();
      _receivedForMePatientReferrals.clear();
      _clinicPatientReferrals.clear();
      _clinicReferralsOwnerId = '';
      _clinicReferralsOwnerName = '';
      _adminPatientReferrals.clear();
      _medicalRecords.clear();
      _doctorSharedRecords.clear();
      _clinicSharedRecords.clear();
      _appNotifications.clear();
      _isClinicMode = false;
      _authenticatedClinicId = '';
      _authenticatedClinicName = '';
      _authenticatedClinicLocation = '';
      _authenticatedClinicPhone = '';
      _authenticatedClinicEmail = '';
      _authenticatedClinicIsFeatured = false;
      _authenticatedClinicFeaturedPlan = '';
      _authenticatedClinicCoverUrl = '';
      _authenticatedClinicCoverBytes = null;
      _clinicCoverBytesByKey.clear();
      _clinicCoverUrlByKey.clear();
      _clinicFeaturedByKey.clear();
      _clinicFeaturedPlanByKey.clear();
      _availabilityCache.clear();
      _doctorScheduleCache.clear();
      _blockedDatesCache.clear();
      notifyListeners();
    } catch (e) {
      debugPrint('Error clearing all local data: $e');
    }
  }

  void updatePatientProfile({
    String id = '',
    required String name,
    required String email,
    required String phone,
    required String age,
    required String gender,
    required String bloodGroup,
    required String emergencyContact,
    String address = '',
    String city = '',
    String pincode = '',
    String state = '',
    String? district,
    String? districtId,
    List<String>? languages,
    Uint8List? photoBytes,
    String? profileImageUrl,
    bool preserveExistingPhoto = true,
    bool syncRemote = true,
  }) {
    final previousPatientId = currentPatient.id.trim();
    final effectiveId = id.trim().isNotEmpty ? id.trim() : previousPatientId;
    final bool patientSwitched =
        effectiveId.isNotEmpty && effectiveId != previousPatientId;
    final bool canPreserveCurrent = preserveExistingPhoto && !patientSwitched;

    final cleanEmailKey = email.trim().toLowerCase();
    if (photoBytes != null && cleanEmailKey.isNotEmpty) {
      _userPhotoCache[cleanEmailKey] = photoBytes;
    }
    final normalizedIncomingPhoto =
        PatientProfile.parseProfilePhoto(profileImageUrl);
    final resolvedPhotoBytes = photoBytes ?? normalizedIncomingPhoto.bytes;
    final resolvedIncomingUrl = normalizedIncomingPhoto.url ??
        ((profileImageUrl != null &&
                profileImageUrl.trim().isNotEmpty &&
                profileImageUrl.trim().toLowerCase() != 'null' &&
                resolvedPhotoBytes == null)
            ? profileImageUrl.trim()
            : null);
    final cachedPhoto = resolvedPhotoBytes ??
        (canPreserveCurrent
            ? ((cleanEmailKey.isNotEmpty
                    ? _userPhotoCache[cleanEmailKey]
                    : null) ??
                currentPatient.photoBytes)
            : null);
    final effectiveImageUrl = resolvedIncomingUrl ??
        (canPreserveCurrent && resolvedPhotoBytes == null
            ? currentPatient.profileImageUrl
            : null);
    final effectiveLanguages = languages != null
        ? PatientProfile.parseLanguages(languages)
        : (patientSwitched
            ? <String>[]
            : List<String>.from(currentPatient.cleanLanguages));
    final effectiveState = state.trim().isNotEmpty
        ? state.trim()
        : (patientSwitched ? '' : currentPatient.state);
    final effectiveDistrict = (district != null && district.trim().isNotEmpty)
        ? district.trim()
        : (patientSwitched ? null : currentPatient.district);
    final effectiveDistrictId =
        (districtId != null && districtId.trim().isNotEmpty)
            ? districtId.trim()
            : (patientSwitched ? null : currentPatient.districtId);
    final cleanGender =
        gender.trim().toLowerCase() == 'null' ? '' : gender.trim();
    final cleanAge = age.trim().toLowerCase() == 'null' ? '' : age.trim();
    final cleanPincode =
        pincode.trim().toLowerCase() == 'null' ? '' : pincode.trim();

    if (patientSwitched) {
      _myDoctorIds.clear();
      _myDoctorProfiles.clear();
      _myDoctorsOwnerPatientId = '';
      _myDoctorsMutationEpoch++;
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = '';
      _myClinicsMutationEpoch++;
      _appNotifications.removeWhere(
          (n) => n.recipientRole.trim().toLowerCase() == 'patient');
    }

    final incomingName = name.trim();
    final effectiveName = (incomingName.isEmpty ||
            incomingName.toLowerCase() == 'patient' ||
            incomingName.toLowerCase().startsWith('user_'))
        ? (!patientSwitched && currentPatient.hasValidFullName
            ? currentPatient.name.trim()
            : 'Patient')
        : incomingName;

    currentPatient = PatientProfile(
      id: effectiveId,
      name: effectiveName,
      email: email.trim().isEmpty ? 'patient@dentaguru.com' : email.trim(),
      phone: phone.trim(),
      age: cleanAge,
      gender: cleanGender,
      bloodGroup: bloodGroup.trim(),
      emergencyContact: emergencyContact.trim().isEmpty
          ? phone.trim()
          : emergencyContact.trim(),
      address: address.trim(),
      city: city.trim(),
      pincode: cleanPincode,
      state: effectiveState,
      district: effectiveDistrict,
      districtId: effectiveDistrictId,
      languages: effectiveLanguages,
      photoBytes: cachedPhoto,
      profileImageUrl: effectiveImageUrl,
    );
    _saveToStorage();
    if (patientSwitched) {
      syncMyDoctorsFromApi();
      syncMyFavouriteClinicsFromApi();
    }

    if (syncRemote &&
        (email.trim().isNotEmpty ||
            phone.trim().isNotEmpty ||
            effectiveId.isNotEmpty)) {
      final String prefLangStr = effectiveLanguages.join(', ');
      if (effectiveLanguages.isNotEmpty) {
        PatientLocaleService().setLanguage(
          prefLangStr,
          patientId: effectiveId,
        );
      }
      SessionService().updateSessionUser(
        name: currentPatient.name,
        phone: currentPatient.phone.isNotEmpty ? currentPatient.phone : null,
        email: currentPatient.email.isNotEmpty ? currentPatient.email : null,
        additionalMetadata: {
          'age': cleanAge,
          'gender': cleanGender,
          'pincode': cleanPincode,
          'city': city.trim(),
          'address': address.trim(),
          'bloodGroup': currentPatient.bloodGroup,
          'emergencyContact': currentPatient.emergencyContact,
          'languages': effectiveLanguages,
          'preferredLanguage': prefLangStr,
        },
      );
      try {
        final photoPayload = cachedPhoto != null
            ? 'data:image/png;base64,${base64Encode(cachedPhoto)}'
            : effectiveImageUrl;
        ApiService().updatePatientProfileApi(
          patientId: effectiveId,
          name: currentPatient.name,
          age: cleanAge,
          gender: cleanGender,
          pincode: cleanPincode,
          city: city.trim(),
          address: address.trim(),
          bloodGroup: currentPatient.bloodGroup,
          emergencyContact: currentPatient.emergencyContact,
          languages: effectiveLanguages,
          preferredLanguage: prefLangStr,
          profilePhoto: photoPayload,
          completeProfile: false,
        );
      } catch (_) {}
      syncAllDataFromApi();
    }

    notifyListeners();
  }

  /// Authoritatively persists Patient profile edits to Express/Supabase BEFORE updating local state.
  /// Never mutates cached profile, SessionService, or storage when the backend rejects or fails.
  Future<Map<String, dynamic>> persistPatientProfile({
    String id = '',
    required String name,
    required String email,
    required String phone,
    required String age,
    required String gender,
    required String bloodGroup,
    required String emergencyContact,
    String address = '',
    String city = '',
    String pincode = '',
    String state = '',
    String? district,
    String? districtId,
    List<String>? languages,
    Uint8List? photoBytes,
    String? profileImageUrl,
    bool preserveExistingPhoto = true,
    bool removePhoto = false,
  }) async {
    final sess = SessionService().currentSession;
    final effectiveId = id.trim().isNotEmpty
        ? id.trim()
        : (currentPatient.id.trim().isNotEmpty
            ? currentPatient.id.trim()
            : (sess?.userId.trim() ?? ''));
    if (effectiveId.isEmpty) {
      return {
        'success': false,
        'message': 'No active patient session found. Please sign in again.',
      };
    }

    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      return {'success': false, 'message': 'Full name is required.'};
    }

    final cleanEmailKey = email.trim().toLowerCase();
    final cachedPhoto = removePhoto
        ? null
        : (photoBytes ??
            (preserveExistingPhoto
                ? ((cleanEmailKey.isNotEmpty
                        ? _userPhotoCache[cleanEmailKey]
                        : null) ??
                    currentPatient.photoBytes)
                : null));
    final effectiveImageUrl = removePhoto
        ? null
        : ((profileImageUrl != null && profileImageUrl.trim().isNotEmpty)
            ? profileImageUrl.trim()
            : (preserveExistingPhoto && photoBytes == null
                ? currentPatient.profileImageUrl
                : null));
    final effectiveLanguages = languages != null
        ? PatientProfile.parseLanguages(languages)
        : List<String>.from(currentPatient.cleanLanguages);
    final prefLangStr = effectiveLanguages.join(', ');
    final cleanGender =
        gender.trim().toLowerCase() == 'null' ? '' : gender.trim();
    final cleanAge = age.trim().toLowerCase() == 'null' ? '' : age.trim();
    final cleanPincode =
        pincode.trim().toLowerCase() == 'null' ? '' : pincode.trim();
    final effectiveState =
        state.trim().isNotEmpty ? state.trim() : currentPatient.state.trim();
    final resolvedEmergency = emergencyContact.trim().isNotEmpty
        ? emergencyContact.trim()
        : (phone.trim().isNotEmpty
            ? phone.trim()
            : currentPatient.emergencyContact);
    final resolvedBlood = bloodGroup.trim().isNotEmpty
        ? bloodGroup.trim()
        : currentPatient.bloodGroup.trim();

    String? photoPayload;
    if (removePhoto) {
      photoPayload = '';
    } else if (photoBytes != null && photoBytes.isNotEmpty) {
      // Upload newly selected / modified profile image into `dentaguru-storage/avatars/...`
      // so PostgreSQL stores the Supabase Storage public URL instead of raw base64.
      if (_api.hasUpdatePatientProfileTestOverride) {
        photoPayload = 'data:image/png;base64,${base64Encode(photoBytes)}';
      } else {
        final uploadRes = await _api.uploadProfilePhotoToStorage(
          bytes: photoBytes,
          filename: 'patient_${effectiveId}_avatar.jpg',
          folder: 'avatars',
        );
        if (uploadRes['success'] != true ||
            (uploadRes['url'] ?? '').toString().trim().isEmpty) {
          return {
            'success': false,
            'message': uploadRes['message']?.toString() ??
                'Could not upload profile photo to Supabase Storage.',
          };
        }
        photoPayload = uploadRes['url'].toString().trim();
      }
    } else if (effectiveImageUrl != null && effectiveImageUrl.trim().isNotEmpty) {
      photoPayload = effectiveImageUrl.trim();
    } else if (cachedPhoto != null && cachedPhoto.isNotEmpty) {
      photoPayload = 'data:image/png;base64,${base64Encode(cachedPhoto)}';
    }

    final previousPatientPhotoUrl = currentPatient.profileImageUrl;
    final apiRes = await _api.updatePatientProfileApi(
      patientId: effectiveId,
      name: cleanName,
      email: email.trim().isNotEmpty ? email.trim() : null,
      age: cleanAge,
      gender: cleanGender,
      pincode: cleanPincode,
      city: city.trim(),
      address: address.trim(),
      state: effectiveState.isNotEmpty ? effectiveState : null,
      district: (district != null && district.trim().isNotEmpty)
          ? district.trim()
          : null,
      districtId: (districtId != null && districtId.trim().isNotEmpty)
          ? districtId.trim()
          : null,
      bloodGroup: resolvedBlood,
      emergencyContact: resolvedEmergency,
      languages: effectiveLanguages,
      preferredLanguage: prefLangStr,
      profilePhoto: photoPayload,
      removeProfilePhoto: removePhoto,
      completeProfile: false,
    );

    if (apiRes['success'] != true) {
      return {
        'success': false,
        if (apiRes['code'] != null) 'code': apiRes['code'],
        'message': apiRes['message']?.toString() ??
            'Failed to save patient profile. Please try again.',
      };
    }
    if (removePhoto || (photoPayload != null && photoPayload.isNotEmpty)) {
      GsImageCacheManager.evictImageUrl(previousPatientPhotoUrl);
    }
    if (removePhoto && cleanEmailKey.isNotEmpty) {
      _userPhotoCache.remove(cleanEmailKey);
    }

    final returnedUser = apiRes['user'] is Map
        ? Map<String, dynamic>.from(apiRes['user'] as Map)
        : const <String, dynamic>{};
    final persistedPhotoUrl = removePhoto
        ? ''
        : (returnedUser['profilePhoto'] ?? returnedUser['profile_photo'] ?? '')
            .toString()
            .trim();

    updatePatientProfile(
      id: effectiveId,
      name: cleanName,
      email: email.trim().isNotEmpty ? email.trim() : currentPatient.email,
      phone: phone.trim().isNotEmpty ? phone.trim() : currentPatient.phone,
      age: cleanAge,
      gender: cleanGender,
      bloodGroup: resolvedBlood,
      emergencyContact: resolvedEmergency,
      address: address.trim(),
      city: city.trim(),
      pincode: cleanPincode,
      state: (returnedUser['state'] ?? effectiveState).toString().trim(),
      languages: effectiveLanguages,
      photoBytes: removePhoto ? null : cachedPhoto,
      profileImageUrl: removePhoto
          ? null
          : (persistedPhotoUrl.isNotEmpty
              ? persistedPhotoUrl
              : (photoPayload != null && photoPayload.startsWith('http')
                  ? photoPayload
                  : effectiveImageUrl)),
      preserveExistingPhoto: !removePhoto,
      syncRemote: false,
    );

    if (returnedUser.isNotEmpty) {
      final resolvedDist = resolvePatientDistrictStrict(
        districtId:
            (returnedUser['districtId'] ?? returnedUser['district_id'] ?? '')
                .toString(),
        district: (returnedUser['district'] ?? '').toString(),
        city: (returnedUser['city'] ?? city).toString(),
        state: (returnedUser['state'] ?? effectiveState).toString(),
        pincode: (returnedUser['pincode'] ?? cleanPincode).toString(),
      );
      currentPatient.districtId = resolvedDist.districtId;
      currentPatient.district = resolvedDist.districtName;
      currentPatient.districtIdentificationStatus = resolvedDist.status;
    }

    if (effectiveLanguages.isNotEmpty) {
      await PatientLocaleService().restoreLanguageForPatient(
        patientId: effectiveId,
        serverPreferredLanguage: prefLangStr,
        fallbackLanguages: effectiveLanguages,
      );
    }

    await SessionService().updateSessionUser(
      name: currentPatient.name,
      phone: currentPatient.phone.isNotEmpty ? currentPatient.phone : null,
      email: currentPatient.email.isNotEmpty ? currentPatient.email : null,
      additionalMetadata: {
        'age': cleanAge,
        'gender': cleanGender,
        'pincode': cleanPincode,
        'city': city.trim(),
        'state': currentPatient.state,
        'address': address.trim(),
        if (currentPatient.districtId != null)
          'districtId': currentPatient.districtId,
        if (currentPatient.district?.trim().isNotEmpty == true)
          'district': currentPatient.district,
        'bloodGroup': currentPatient.bloodGroup,
        'emergencyContact': currentPatient.emergencyContact,
        'languages': effectiveLanguages,
        'preferredLanguage': prefLangStr,
        if (removePhoto)
          'profilePhoto': ''
        else if (persistedPhotoUrl.isNotEmpty)
          'profilePhoto': persistedPhotoUrl
        else if (photoPayload != null && photoPayload.startsWith('http'))
          'profilePhoto': photoPayload,
      },
    );

    return {
      'success': true,
      'message':
          apiRes['message']?.toString() ?? 'Profile updated successfully.',
      if (apiRes['user'] != null) 'user': apiRes['user'],
    };
  }

  /// Persists deferred Patient Profile Completion against the existing authenticated Patient ID
  /// without creating duplicate accounts.
  Future<Map<String, dynamic>> completePatientProfile({
    required Uint8List? photoBytes,
    String? profileImageUrl,
    required String pincode,
    required String age,
    required String gender,
    String? name,
    String? city,
    String? address,
    String? bloodGroup,
    List<String>? languages,
  }) async {
    final cleanPin = pincode.trim();
    final cleanAge = age.trim();
    final cleanGender = gender.trim();
    final cleanNameInput = (name ?? '').trim();
    final cleanAddressInput =
        address != null ? address.trim() : currentPatient.address.trim();
    final cleanBloodInput = bloodGroup != null
        ? bloodGroup.trim()
        : currentPatient.bloodGroup.trim();
    final effectiveLanguages = languages != null
        ? PatientProfile.parseLanguages(languages)
        : List<String>.from(currentPatient.cleanLanguages);
    final effectivePreferredLanguage = effectiveLanguages.join(', ');
    final effectiveBytes = photoBytes ?? currentPatient.photoBytes;
    final effectiveUrl =
        (profileImageUrl != null && profileImageUrl.trim().isNotEmpty)
            ? profileImageUrl.trim()
            : currentPatient.profileImageUrl;
    final bool hasImage =
        (effectiveBytes != null && effectiveBytes.isNotEmpty) ||
            (effectiveUrl != null && effectiveUrl.isNotEmpty);

    if (PatientProfileRequirementsConfig.requireProfileImage && !hasImage) {
      return {'success': false, 'message': 'Please upload a profile image.'};
    }
    if (PatientProfileRequirementsConfig.requireFullName &&
        cleanNameInput.isEmpty &&
        !currentPatient.hasValidFullName) {
      return {'success': false, 'message': 'Please enter your full name.'};
    }
    if (PatientProfileRequirementsConfig.requireAddress &&
        cleanAddressInput.isEmpty) {
      return {'success': false, 'message': 'Please enter your address.'};
    }
    if (PatientProfileRequirementsConfig.requirePincode ||
        cleanPin.isNotEmpty) {
      if (!RegExp(r'^\d{6}$').hasMatch(cleanPin)) {
        return {
          'success': false,
          'message': 'Please enter a valid 6-digit pincode.'
        };
      }
    }
    if (PatientProfileRequirementsConfig.requireAge || cleanAge.isNotEmpty) {
      final parsedAge = int.tryParse(cleanAge);
      if (!RegExp(r'^\d+$').hasMatch(cleanAge) ||
          parsedAge == null ||
          parsedAge < 1 ||
          parsedAge > 120) {
        return {
          'success': false,
          'message': 'Please enter a valid age between 1 and 120.'
        };
      }
    }
    if (PatientProfileRequirementsConfig.requireGender &&
        (cleanGender.isEmpty || cleanGender.toLowerCase() == 'null')) {
      return {'success': false, 'message': 'Please select your gender.'};
    }
    if (PatientProfileRequirementsConfig.requirePreferredLanguage &&
        effectiveLanguages.isEmpty) {
      return {
        'success': false,
        'message': 'Please select at least one preferred language.'
      };
    }
    if (PatientProfileRequirementsConfig.requireBloodGroup &&
        cleanBloodInput.isEmpty) {
      return {'success': false, 'message': 'Please select your blood group.'};
    }

    final sess = SessionService().currentSession;
    final existingPatientId = currentPatient.id.trim().isNotEmpty
        ? currentPatient.id.trim()
        : (sess?.userId.trim() ?? '');
    if (existingPatientId.isEmpty) {
      return {
        'success': false,
        'message': 'No active patient session found. Please sign in again.'
      };
    }

    String photoData = effectiveUrl ?? '';
    if (effectiveBytes != null && effectiveBytes.isNotEmpty) {
      if (_api.hasUpdatePatientProfileTestOverride) {
        photoData = 'data:image/png;base64,${base64Encode(effectiveBytes)}';
      } else {
        final uploadRes = await _api.uploadProfilePhotoToStorage(
          bytes: effectiveBytes,
          filename: 'patient_${existingPatientId}_avatar.jpg',
          folder: 'avatars',
        );
        if (uploadRes['success'] == true &&
            (uploadRes['url'] ?? '').toString().trim().isNotEmpty) {
          photoData = uploadRes['url'].toString().trim();
        } else {
          photoData = 'data:image/png;base64,${base64Encode(effectiveBytes)}';
        }
      }
    }
    final effectiveName = cleanNameInput.isNotEmpty
        ? cleanNameInput
        : (currentPatient.name.trim().isNotEmpty
            ? currentPatient.name.trim()
            : (sess?.name ?? 'Patient'));
    final effectiveCity = (city != null && city.trim().isNotEmpty)
        ? city.trim()
        : currentPatient.city;

    final previousPatientPhotoUrl = currentPatient.profileImageUrl;
    final apiRes = await _api.updatePatientProfileApi(
      patientId: existingPatientId,
      pincode: cleanPin,
      age: cleanAge,
      gender: cleanGender,
      profilePhoto: photoData.isNotEmpty ? photoData : null,
      name: effectiveName,
      city: effectiveCity,
      address: cleanAddressInput,
      bloodGroup: cleanBloodInput,
      languages: effectiveLanguages,
      preferredLanguage: effectivePreferredLanguage,
      completeProfile: true,
    );

    if (apiRes['success'] != true) {
      return {
        'success': false,
        'message':
            apiRes['message']?.toString() ?? 'Failed to save profile details.',
      };
    }
    if (photoData.isNotEmpty) {
      GsImageCacheManager.evictImageUrl(previousPatientPhotoUrl);
    }

    updatePatientProfile(
      id: existingPatientId,
      name: effectiveName,
      email: currentPatient.email.isNotEmpty
          ? currentPatient.email
          : (sess?.email ?? ''),
      phone: currentPatient.phone.isNotEmpty
          ? currentPatient.phone
          : (sess?.phone ?? ''),
      age: cleanAge,
      gender: cleanGender,
      bloodGroup: cleanBloodInput,
      emergencyContact: currentPatient.emergencyContact,
      address: cleanAddressInput,
      city: effectiveCity,
      pincode: cleanPin,
      state: currentPatient.state,
      languages: effectiveLanguages,
      photoBytes: effectiveBytes,
      profileImageUrl: effectiveBytes == null ? effectiveUrl : null,
      preserveExistingPhoto: true,
      syncRemote: false,
    );

    if (effectiveLanguages.isNotEmpty) {
      await PatientLocaleService().restoreLanguageForPatient(
        patientId: existingPatientId,
        serverPreferredLanguage: effectivePreferredLanguage,
        fallbackLanguages: effectiveLanguages,
      );
    }

    // Bump sync epoch BEFORE committing verified registration state so any
    // older in-flight GET /auth/patient/profile cannot overwrite completion.
    _patientProfileSyncEpoch++;
    _patientProfileVerifyInFlight = null;
    _patientProfileVerifyInFlightUserId = '';

    await SessionService().updateSessionUser(
      name: effectiveName,
      additionalMetadata: {
        'age': cleanAge,
        'gender': cleanGender,
        'pincode': cleanPin,
        'city': effectiveCity,
        'address': cleanAddressInput,
        'bloodGroup': cleanBloodInput,
        'languages': effectiveLanguages,
        'preferredLanguage': effectivePreferredLanguage,
        if (photoData.isNotEmpty) 'profilePhoto': photoData,
        'isProfileComplete': true,
        'profileCompleted': true,
        'isNewPatient': false,
        'requiresProfileCompletion': false,
      },
    );

    _patientRegistrationUserId = existingPatientId;
    _patientRegistrationStatus = PatientRegistrationStatus.registered;
    _patientRegistrationError = null;
    notifyListeners();

    // Refresh remote patient profile in the background with epoch protection
    // (sessionAlreadyCompleted ensures this never downgrades verified status).
    unawaited(syncCurrentPatientProfileFromApi(forceRefresh: true));

    return {'success': true, 'message': 'Profile completed successfully.'};
  }

  /// Clears cached active doctor profile, received referrals, assigned requests, and notifications on logout or account switch.
  void clearDoctorSessionCache() {
    currentDoctor = null;
    _isDentistMode = false;
    _doctorReceivedPatientReferrals.clear();
    _doctorReceivedReferralsOwnerId = '';
    _myCreatedPatientReferrals.clear();
    _receivedForMePatientReferrals.clear();
    _dentistAssignedRequests.clear();
    _doctorOwnedPatients.clear();
    _doctorOwnedPatientsOwnerId = '';
    _doctorFavouriteDoctors.clear();
    _doctorFavouriteDoctorIds.clear();
    _doctorFavouriteDoctorsOwnerId = '';
    _doctorFavouriteClinicIds.clear();
    _doctorFavouriteClinicsOwnerId = '';
    _doctorFavouriteClinicsError = null;
    _lastDoctorFavouriteClinicActionError = null;
    _doctorSharedRecords.clear();
    _clinicSharedRecords.clear();
    _appNotifications.clear();
    unawaited(AppBadgeService().clearBadge());
    notifyListeners();
  }

  /// Clears cached per-clinic Favourite Doctors and Favourite Clinics on logout or clinic account switch.
  void clearClinicSessionCache() {
    _clinicFavouriteDoctors.clear();
    _clinicFavouriteDoctorIds.clear();
    _clinicFavouriteDoctorsOwnerId = '';
    _clinicFavouriteDoctorsError = null;
    _lastClinicFavouriteDoctorActionError = null;
    _clinicFavouriteClinicIds.clear();
    _clinicFavouriteClinicsOwnerId = '';
    _clinicFavouriteClinicsError = null;
    _lastClinicFavouriteClinicActionError = null;
    _appNotifications.clear();
    _pendingReadNotificationIds.clear();
    _localConfirmedReadNotificationIds.clear();
    notifyListeners();
  }

  /// Unified account-switch and logout cache wipe across ALL roles (Patient,
  /// Doctor, Clinic, Sub-Admin, Main Admin) so zero stale lists or PHI ever leak
  /// across accounts on shared devices.
  Future<void> clearAllAccountCaches() async {
    currentPatient = PatientProfile();
    currentDoctor = null;
    _isAdminMode = false;
    _isSubAdminMode = false;
    _subAdminId = '';
    _subAdminName = '';
    _subAdminEmail = '';
    _subAdminPhone = '';
    _subAdminStatus = 'ACTIVE';
    _subAdminPermissions.clear();
    _subAdminDistricts.clear();
    _subAdmins.clear();
    _isClinicMode = false;
    _authenticatedClinicId = '';
    _authenticatedClinicName = '';
    _authenticatedClinicLocation = '';
    _authenticatedClinicPhone = '';
    _authenticatedClinicEmail = '';
    _authenticatedClinicIsFeatured = false;
    _authenticatedClinicFeaturedPlan = '';
    _authenticatedClinicCoverUrl = '';
    _authenticatedClinicCoverBytes = null;
    _clinicCoverBytesByKey.clear();
    _clinicCoverUrlByKey.clear();
    _clinicFeaturedByKey.clear();
    _clinicFeaturedPlanByKey.clear();
    _isDentistMode = false;
    _requests.clear();
    _dentistAssignedRequests.clear();
    _syncedAppointmentIds.clear();
    _syncedProblemRequestIds.clear();
    _hasSyncedDoctorActivity = false;
    _isSyncingDoctorActivity = false;
    _doctorActivitySyncError = null;
    _isSyncingMyReferrals = false;
    _hasSyncedMyReferrals = false;
    _myReferralsSyncError = null;
    _medicalRecords.clear();
    _doctorSharedRecords.clear();
    _clinicSharedRecords.clear();
    _allPatients.clear();
    _allDoctors.clear();
    _myDoctorProfiles.clear();
    _allClinics.clear();
    _doctorOwnedPatients.clear();
    _doctorOwnedPatientsOwnerId = '';
    _doctorFavouriteDoctors.clear();
    _doctorFavouriteDoctorIds.clear();
    _doctorFavouriteDoctorsOwnerId = '';
    _doctorFavouriteClinicIds.clear();
    _doctorFavouriteClinicsOwnerId = '';
    _doctorFavouriteClinicsError = null;
    _lastDoctorFavouriteClinicActionError = null;
    _clinicFavouriteDoctors.clear();
    _clinicFavouriteDoctorIds.clear();
    _clinicFavouriteDoctorsOwnerId = '';
    _clinicFavouriteDoctorsError = null;
    _lastClinicFavouriteDoctorActionError = null;
    _clinicFavouriteClinicIds.clear();
    _clinicFavouriteClinicsOwnerId = '';
    _clinicFavouriteClinicsError = null;
    _lastClinicFavouriteClinicActionError = null;
    _myCreatedPatientReferrals.clear();
    _doctorReceivedPatientReferrals.clear();
    _receivedForMePatientReferrals.clear();
    _clinicPatientReferrals.clear();
    _clinicReferralsOwnerId = '';
    _clinicReferralsOwnerName = '';
    _adminPatientReferrals.clear();
    _myDoctorIds.clear();
    _myDoctorsOwnerPatientId = '';
    _myDoctorsMutationEpoch++;
    _myClinicIds.clear();
    _myClinicsOwnerPatientId = '';
    _myClinicsMutationEpoch++;
    _assignmentHistory.clear();
    _assignmentStats.clear();
    _districtReports.clear();
    _specialtyAnalyticsReport.clear();
    _availabilityCache.clear();
    _userPhotoCache.clear();
    _appNotifications.clear();
    _inFlightSyncs.clear();
    _syncAllInFlight = null;
    _patientProfileSyncEpoch++;
    _patientProfileVerifyInFlight = null;
    _patientProfileVerifyInFlightUserId = '';
    _patientRegistrationUserId = '';
    _patientRegistrationStatus = PatientRegistrationStatus.loading;
    _patientRegistrationError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('dentaguru_patient_profile');
      await prefs.remove('dentaguru_current_doctor');
      await prefs.remove('dentaguru_requests');
      await prefs.remove('dentaguru_dentist_assigned_requests');
      await prefs.remove('dentaguru_medical_records');
      await prefs.remove('dentaguru_all_patients');
      await prefs.remove('dentaguru_my_doctor_ids');
      await prefs.remove('dentaguru_my_clinic_ids');
      await prefs.remove('dentaguru_app_notifications');
      await prefs.remove('dentaguru_sub_admin_session');
    } catch (_) {}
    await AppBadgeService().clearBadge();
    notifyListeners();
  }

  /// Clears cached active patient profile, operational history lists, and
  /// per-patient Favourite Doctors/Clinics on logout or user switch so stale
  /// records from a previous account can NEVER leak into a new OTP patient.
  Future<void> clearPatientSessionCache() async {
    await clearAllAccountCaches();
  }

  Future<void> updatePatientLanguages(
    List<String> languages, {
    String? preferredLanguage,
  }) async {
    final cleaned = languages
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toSet()
        .toList();
    final effectiveLanguages =
        cleaned.isNotEmpty ? cleaned : <String>['English'];
    final activeLang =
        (preferredLanguage != null && preferredLanguage.trim().isNotEmpty)
            ? preferredLanguage.trim()
            : effectiveLanguages.join(', ');

    currentPatient.languages = effectiveLanguages;
    await PatientLocaleService().setLanguage(
      activeLang,
      patientId: currentPatient.id.trim().isNotEmpty
          ? currentPatient.id.trim()
          : (SessionService().currentSession?.userId ?? ''),
    );
    await _saveToStorage();
    notifyListeners();

    final resolvedPid = currentPatient.id.trim().isNotEmpty
        ? currentPatient.id.trim()
        : (SessionService().currentSession?.userId ?? '');

    try {
      await SessionService().updateSessionUser(
        additionalMetadata: {
          'languages': effectiveLanguages,
          'preferredLanguage': activeLang,
        },
      );
    } catch (_) {}

    // Persist authoritatively via Express backend (with 24/7 direct Supabase merge fallback)
    if (resolvedPid.isNotEmpty) {
      try {
        await ApiService().updatePatientProfileApi(
          patientId: resolvedPid,
          languages: effectiveLanguages,
          preferredLanguage: activeLang,
          completeProfile: currentPatient.isProfileComplete,
        );
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> deleteCurrentPatientAccount() async {
    final pId = currentPatient.id.trim();

    // Authoritative Express Backend permanent cascade purge (must succeed before wiping local state)
    final apiRes = await ApiService().deleteMyAccount();
    if (apiRes['success'] != true) {
      return {
        'success': false,
        if (apiRes['statusCode'] != null) 'statusCode': apiRes['statusCode'],
        'message': apiRes['message']?.toString() ??
            'Unable to delete patient account right now. Please check your connection and try again.',
      };
    }

    if (pId.isNotEmpty) {
      _allPatients.removeWhere((p) => p.id.trim() == pId);
    }
    await clearAllData();
    return {
      'success': true,
      'message': apiRes['message']?.toString() ??
          'Patient account permanently deleted.',
    };
  }

  /// Permanently delete currently logged-in Doctor account via authoritative Express Backend
  Future<Map<String, dynamic>> deleteCurrentDoctorAccount() async {
    final doc = currentDoctor;
    final dId = doc?.id.trim() ?? '';
    final uId = doc?.userId.trim() ?? '';

    // Authoritative Express Backend permanent cascade purge (must succeed before wiping local state)
    final selfRes = await ApiService().deleteMyAccount();
    if (selfRes['success'] != true) {
      return {
        'success': false,
        if (selfRes['statusCode'] != null) 'statusCode': selfRes['statusCode'],
        'message': selfRes['message']?.toString() ??
            'Unable to delete doctor account right now. Please check your connection and try again.',
      };
    }

    _allDoctors.removeWhere((d) =>
        (dId.isNotEmpty && d.id.trim() == dId) ||
        (uId.isNotEmpty && d.userId.trim() == uId));
    await clearAllDataAndStorage();
    return {
      'success': true,
      'message': selfRes['message']?.toString() ??
          'Doctor account permanently deleted.',
    };
  }

  /// Permanently delete currently logged-in Clinic account via authoritative Express Backend
  Future<Map<String, dynamic>> deleteCurrentClinicAccount({
    String? clinicId,
    String? clinicName,
  }) async {
    final cId = (clinicId ?? _authenticatedClinicId).trim();
    final cName = (clinicName ?? _authenticatedClinicName).trim();

    // Authoritative Express Backend permanent cascade purge (must succeed before wiping local state)
    final selfRes = await ApiService().deleteMyAccount();
    if (selfRes['success'] != true) {
      return {
        'success': false,
        if (selfRes['statusCode'] != null) 'statusCode': selfRes['statusCode'],
        'message': selfRes['message']?.toString() ??
            'Unable to delete clinic account right now. Please check your connection and try again.',
      };
    }

    // Clear local state ONLY after server confirms permanent deletion
    if (cId.isNotEmpty) {
      _allClinics.removeWhere((c) => c.id == cId);
    }
    if (cName.isNotEmpty) {
      _allClinics.removeWhere(
          (c) => c.clinicName.toLowerCase() == cName.toLowerCase());
    }
    clearDoctorSessionCache();
    await clearClinicSession();
    await _saveToStorage();
    notifyListeners();

    return {
      'success': true,
      'message': selfRes['message']?.toString() ??
          'Clinic account permanently deleted.',
    };
  }

  Future<Map<String, dynamic>> submitProblem({
    required String problemCategory,
    required String problemDescription,
    required String severity,
    String? specialty,
    String symptoms = '',
    String preferredLocation = '',
    List<String> attachments = const [],
    String? preferredDoctorId,
    String? preferredDoctorName,
    String? preferredDoctorClinic,
    String? referringDentistId,
    String? referringDentistName,
    String? escalationType,
  }) async {
    String pName = currentPatient.name.trim();
    if (pName.isEmpty || pName.toLowerCase() == 'patient') {
      pName = currentPatient.name.isNotEmpty ? currentPatient.name : 'Patient';
    }
    final String pPhone = currentPatient.phone.trim();
    String pCity = currentPatient.city.trim();
    String pPincode = currentPatient.pincode.trim();
    String pState = currentPatient.state.trim();

    if (pCity.isEmpty && _allPatients.isNotEmpty) {
      final match = _allPatients.firstWhere(
        (p) =>
            (p.email.isNotEmpty &&
                p.email.toLowerCase() == currentPatient.email.toLowerCase()) &&
            p.city.isNotEmpty,
        orElse: () => PatientProfile(),
      );
      if (match.city.isNotEmpty) {
        pCity = match.city;
        if (pPincode.isEmpty) pPincode = match.pincode;
        if (pState.isEmpty) pState = match.state;
      }
    }

    final bool isDirectReferral =
        preferredDoctorId != null && preferredDoctorId.isNotEmpty;
    final bool isCoordinatorEscalation = !isDirectReferral &&
        escalationType?.toUpperCase() == 'COORDINATOR_ASSISTANCE';

    // Resolve doctor details if this is a referral
    DoctorModel? doc;
    if (isDirectReferral) {
      final matchIdx = _allDoctors.indexWhere(
        (d) =>
            d.id == preferredDoctorId ||
            d.userId == preferredDoctorId ||
            (preferredDoctorName != null &&
                d.name
                    .toLowerCase()
                    .contains(preferredDoctorName.toLowerCase())),
      );
      if (matchIdx != -1) {
        doc = _allDoctors[matchIdx];
      }
    }

    // Call authoritative backend FIRST; never leave synthetic PR- records when backend fails
    Map<String, dynamic> apiRes;
    try {
      apiRes = await _api.createProblemRequest(
        problemCategory: problemCategory,
        problemDescription: problemDescription,
        symptoms: symptoms,
        preferredLocation: preferredLocation,
        attachments: attachments,
        patientName: pName,
        patientPhone: pPhone,
        specialty: specialty,
        city: pCity,
        pincode: pPincode,
        state: pState,
        preferredDoctorId: preferredDoctorId,
        preferredDoctorName: preferredDoctorName,
        preferredDoctorClinic: preferredDoctorClinic,
        referringDentistId: referringDentistId,
        referringDentistName: referringDentistName,
        escalationType: escalationType,
      );
    } catch (e) {
      debugPrint('Error saving problem request to Supabase DB: $e');
      return {
        'success': false,
        'message':
            'Failed to submit consultation request. Please check your connection and try again.',
      };
    }

    if (apiRes['success'] != true) {
      return {
        ...apiRes,
        'success': false,
        'message': apiRes['message']?.toString() ??
            'Failed to submit consultation request.',
      };
    }

    final serverReq = apiRes['request'] is Map
        ? Map<String, dynamic>.from(apiRes['request'] as Map)
        : null;
    final persistedId =
        (serverReq?['id'] ?? serverReq?['_id'] ?? '').toString().trim();
    final pId =
        currentPatient.id.isNotEmpty ? currentPatient.id : _safeAuthUserId;
    if (persistedId.isNotEmpty) {
      _syncedProblemRequestIds.add(persistedId);
      final newReq = PatientConsultationRequest(
        id: persistedId,
        patientId: pId,
        patientName: pName,
        patientPhone: pPhone,
        problemCategory: problemCategory,
        problemDescription: problemDescription,
        symptoms: symptoms,
        preferredLocation: preferredLocation,
        attachments: attachments,
        severity: severity,
        submittedAt: DateTime.now(),
        status: isDirectReferral
            ? 'DENTIST_ASSIGNED'
            : (isCoordinatorEscalation ? 'Submitted' : 'PENDING_ADMIN_REVIEW'),
        city: pCity,
        pincode: pPincode,
        state: pState,
        preferredDoctorId: preferredDoctorId,
        preferredDoctorName: preferredDoctorName ?? doc?.name,
        preferredDoctorClinic: preferredDoctorClinic ?? doc?.clinicName,
        assignedDoctorId:
            isDirectReferral ? (doc?.id ?? preferredDoctorId) : null,
        assignedDoctorName:
            isDirectReferral ? (doc?.name ?? preferredDoctorName) : null,
        assignedDoctorSpecialty: isDirectReferral
            ? (doc?.specialty.isNotEmpty == true
                ? doc!.specialty
                : (specialty ?? problemCategory))
            : (specialty != null && specialty.trim().isNotEmpty
                ? specialty.trim()
                : null),
        assignedDoctorClinic: isDirectReferral
            ? (doc?.clinicName ?? preferredDoctorClinic)
            : null,
        assignedDoctorPhone: isDirectReferral ? (doc?.phone ?? '') : null,
        assignedDoctorFee:
            isDirectReferral ? (doc?.consultationFee ?? '') : null,
        adminNotes: isDirectReferral
            ? 'Referral directly assigned to ${doc?.name ?? preferredDoctorName}'
            : (isCoordinatorEscalation
                ? 'Coordinator assistance requested${specialty != null && specialty.isNotEmpty ? ' for $specialty' : ''}.'
                : null),
      );
      _requests.removeWhere((r) => r.id == persistedId);
      _requests.insert(0, newReq);
      _saveToStorage();
      notifyListeners();
    }

    await syncProblemRequestsFromApi();
    return {...apiRes, 'success': true};
  }

  /// Coordinator Escalation 6-stage lifecycle helpers & update method
  static const List<String> coordinatorLifecycleStages = <String>[
    'Submitted',
    'Assigned',
    'Contacting Patient',
    'Doctor Identified',
    'Resolved',
    'Closed',
  ];

  Future<Map<String, dynamic>> updateCoordinatorRequestStatus({
    required String requestId,
    required String status,
    String? followUpNote,
    String? coordinatorId,
    String? coordinatorName,
    String? doctorId,
  }) async {
    final res = await _api.updateCoordinatorStatus(
      requestId: requestId,
      status: status,
      followUpNote: followUpNote,
      coordinatorId: coordinatorId,
      coordinatorName: coordinatorName,
      doctorId: doctorId,
    );
    if (res['success'] != true) {
      return {
        ...res,
        'success': false,
        'message': res['message']?.toString() ??
            'Failed to update coordinator status.',
      };
    }
    final idx = _requests.indexWhere((r) => r.id == requestId);
    if (idx != -1 && followUpNote != null && followUpNote.trim().isNotEmpty) {
      _requests[idx].adminNotes = followUpNote.trim();
      _saveToStorage();
      notifyListeners();
    }
    await syncProblemRequestsFromApi();
    return res;
  }

  Future<Map<String, dynamic>> markAdminReviewed(String requestId,
      {String? notes}) async {
    final index = _requests.indexWhere((r) => r.id == requestId);
    if (index == -1) {
      return {'success': false, 'message': 'Request not found.'};
    }
    final req = _requests[index];
    final st = req.status.trim();
    if (st != 'Submitted' &&
        st != 'PENDING_ADMIN_REVIEW' &&
        st != 'SUBMITTED') {
      return {'success': true, 'message': 'Already reviewed.'};
    }

    try {
      final apiRes = await _api.markAdminReviewed(requestId, notes: notes);
      if (apiRes['success'] != true) {
        return {
          'success': false,
          'message': apiRes['message']?.toString() ??
              'Failed to mark request as reviewed.',
        };
      }
      req.status = 'Admin Review';
      if (notes != null && notes.isNotEmpty) req.adminNotes = notes;
      _saveToStorage();
      notifyListeners();
      return {'success': true, 'request': apiRes['request']};
    } catch (e) {
      debugPrint('Error syncing markAdminReviewed to API: $e');
      return {
        'success': false,
        'message': 'Failed to mark request as reviewed.'
      };
    }
  }

  Future<Map<String, dynamic>> assignDoctorToRequest({
    required String requestId,
    required DoctorModel doctor,
    required String adminNotes,
    bool confirmUnavailable = false,
    String? expectedUpdatedAt,
  }) async {
    // Call authoritative Express Backend API FIRST (backend resolves dentists.id / user_id,
    // validates doctor eligibility & availability, enforces atomic concurrency, and persists
    // patient_problem_requests + dentist_suggestions + patient_assignment_history).
    Map<String, dynamic> res;
    try {
      res = await _api.suggestDentist(
        requestId: requestId,
        dentistId: doctor.id,
        notes: adminNotes,
        doctorName: doctor.name,
        doctorSpecialty: doctor.specialty,
        doctorClinic: doctor.clinicName,
        confirmUnavailable: confirmUnavailable,
        expectedUpdatedAt: expectedUpdatedAt,
      );
    } catch (e) {
      debugPrint('Error syncing assignDoctorToRequest to API: $e');
      return {
        'success': false,
        'message':
            'Unable to assign doctor right now. Please check your connection and retry.',
      };
    }

    if (res['success'] != true) {
      // Never mutate local state or report success when the backend rejects or fails the assignment.
      if (res['code'] == 'CONCURRENT_ASSIGNMENT_CONFLICT' ||
          res['code'] == 'REQUEST_STATUS_LOCKED') {
        unawaited(syncProblemRequestsFromApi());
      }
      return {
        ...res,
        'success': false,
        'message':
            (res['message'] ?? 'Failed to assign doctor to this request.')
                .toString(),
      };
    }

    final serverReq = res['request'] is Map
        ? Map<String, dynamic>.from(res['request'] as Map)
        : null;
    final resolvedDoctorId =
        (serverReq?['suggested_dentist_id'] ?? doctor.id).toString().trim();

    for (final req in _requests) {
      if (req.id == requestId) {
        req.status = 'Doctor Assigned';
        req.assignedDoctorId = resolvedDoctorId;
        req.assignedDoctorName = doctor.name;
        req.assignedDoctorSpecialty = doctor.specialty;
        req.assignedDoctorClinic = doctor.clinicName;
        req.adminNotes = adminNotes;
        req.whatsappNotificationSent = true;
      }
    }
    _saveToStorage();
    notifyListeners();

    await Future.wait([
      syncProblemRequestsFromApi(),
      syncAssignmentHistoryFromApi(),
      syncAssignmentStatsFromApi(),
    ]);
    notifyListeners();
    return {
      ...res,
      'success': true,
    };
  }

  /// Retrieves the latest dental consultation / problem request for a given patient
  PatientConsultationRequest? getLatestRequestForPatient(
      PatientProfile patient) {
    final matchingRequests = _requests.where((r) {
      if (patient.id.isNotEmpty &&
          r.patientId != null &&
          r.patientId == patient.id) {
        return true;
      }
      if (patient.phone.isNotEmpty &&
          r.patientPhone.isNotEmpty &&
          r.patientPhone.trim() == patient.phone.trim()) {
        return true;
      }
      if (patient.name.isNotEmpty &&
          r.patientName.isNotEmpty &&
          r.patientName.trim().toLowerCase() ==
              patient.name.trim().toLowerCase()) {
        return true;
      }
      if (patient.email.isNotEmpty &&
          r.patientPhone.isNotEmpty &&
          r.patientPhone.toLowerCase() == patient.email.toLowerCase()) {
        return true;
      }
      return false;
    }).toList();

    if (matchingRequests.isEmpty) return null;

    matchingRequests.sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
    return matchingRequests.first;
  }

  /// Retrieves the currently assigned dentist for a patient
  DoctorModel? getAssignedDoctorForPatient(PatientProfile patient) {
    final req = getLatestRequestForPatient(patient);
    if (req == null) return null;

    final docId = req.assignedDoctorId;
    final docName = req.assignedDoctorName;

    if ((docId == null || docId.trim().isEmpty || docId == 'null') &&
        (docName == null || docName.trim().isEmpty || docName == 'null')) {
      return null;
    }

    // Lookup in _allDoctors
    for (final doc in _allDoctors) {
      if (docId != null && docId.isNotEmpty) {
        if (doc.id == docId || doc.userId == docId) return doc;
      }
      if (docName != null && docName.isNotEmpty) {
        if (doc.name.trim().toLowerCase() == docName.trim().toLowerCase()) {
          return doc;
        }
      }
    }

    // If assigned doctor has basic info stored in request model, build DoctorModel
    if (docName != null && docName.trim().isNotEmpty && docName != 'null') {
      return DoctorModel(
        id: docId ?? 'doc_${DateTime.now().millisecondsSinceEpoch}',
        name: docName,
        specialty: req.assignedDoctorSpecialty ?? 'General Dentistry',
        qualification: 'BDS, MDS',
        experienceYears: 5,
        rating: 5.0,
        reviewCount: 0,
        clinicName: req.assignedDoctorClinic ?? 'GS HEALTH Care Center',
        phone: '',
        email: '',
        status: 'Available',
        nextAvailableSlots: ['10:00 AM', '02:00 PM', '04:30 PM'],
        consultationFee: '',
        city: req.city.isNotEmpty ? req.city : 'Hyderabad',
        state: req.state,
        pincode: req.pincode,
        languages: const ['English', 'Telugu', 'Hindi'],
      );
    }

    return null;
  }

  Future<Map<String, dynamic>> acceptReferralByDentist(String requestId,
      {String? timeSlot, String? date}) async {
    final slotText = (timeSlot != null && timeSlot.trim().isNotEmpty)
        ? timeSlot.trim()
        : 'Today, 2:30 PM';

    final index = _requests.indexWhere((r) =>
        r.id == requestId ||
        r.id.contains(requestId) ||
        requestId.contains(r.id));
    final assignedIndex = _dentistAssignedRequests.indexWhere((r) =>
        r.id == requestId ||
        r.id.contains(requestId) ||
        requestId.contains(r.id));
    final reqObj = index != -1
        ? _requests[index]
        : (assignedIndex != -1
            ? _dentistAssignedRequests[assignedIndex]
            : null);

    // 1. Call authoritative Express backend API FIRST; never mutate local state before confirmation
    Map<String, dynamic> apiRes;
    bool acceptedAppointment = false;
    try {
      final apptRes = await _api.acceptAppointment(requestId);
      if (apptRes['success'] == true) {
        acceptedAppointment = true;
        apiRes = apptRes;
      } else {
        apiRes = await _api.acceptProblemRequest(
          requestId: requestId,
          timeSlot: slotText,
          date: date,
        );
      }
    } catch (e) {
      debugPrint('Backend API acceptReferralByDentist notice: $e');
      return {
        'success': false,
        'message': 'Unable to accept consultation request right now.'
      };
    }

    if (apiRes['success'] != true) {
      return {
        ...apiRes,
        'success': false,
        'message': apiRes['message']?.toString() ??
            'Failed to accept consultation request.',
      };
    }

    if (index != -1) {
      final req = _requests[index];
      req.status = 'Confirmed';
      req.confirmedTimeSlot = slotText;
      if (date != null && date.trim().isNotEmpty) {
        req.confirmedDate = date.trim();
      }
    }
    if (assignedIndex != -1) {
      final req = _dentistAssignedRequests[assignedIndex];
      req.status = 'Confirmed';
      req.confirmedTimeSlot = slotText;
      if (date != null && date.trim().isNotEmpty) {
        req.confirmedDate = date.trim();
      }
    }
    if (index == -1 && assignedIndex != -1) {
      _requests.add(_dentistAssignedRequests[assignedIndex]);
    }

    final reqName = reqObj?.patientName ?? 'Patient';
    final docName = reqObj?.assignedDoctorName ?? 'Your Doctor';
    final category = reqObj?.problemCategory ?? 'Medical Consultation';

    addNotification(
      recipientRole: 'Patient',
      recipientId: (reqObj?.patientId ?? '').trim().isNotEmpty
          ? reqObj!.patientId!.trim()
          : reqName,
      title: '🎉 Consultation Accepted!',
      message:
          '$docName accepted your consultation for $category. Confirmed Time Slot: $slotText',
    );

    addNotification(
      recipientRole: 'Admin',
      recipientId: 'ALL_ADMINS',
      title: '✅ Doctor Accepted Referral',
      message:
          '$docName accepted consultation for $reqName. Time Slot: $slotText',
    );

    _saveToStorage();
    notifyListeners();

    // 2. Link / create appointment only for accepted problem requests when backend did not accept an existing appointment
    if (!acceptedAppointment &&
        reqObj != null &&
        (reqObj.patientId ?? '').trim().isNotEmpty) {
      final docId = (reqObj.assignedDoctorId ?? currentDoctor?.id ?? '').trim();
      String resolvedClinicId = '';
      if (docId.isNotEmpty) {
        final matchedDoc = _allDoctors
            .where((d) => d.id == docId || d.userId == docId)
            .firstOrNull;
        if (matchedDoc != null && matchedDoc.clinicId.trim().isNotEmpty) {
          resolvedClinicId = matchedDoc.clinicId.trim();
        }
      }
      if (resolvedClinicId.isEmpty &&
          currentDoctor != null &&
          currentDoctor!.clinicId.trim().isNotEmpty) {
        resolvedClinicId = currentDoctor!.clinicId.trim();
      }
      if (resolvedClinicId.isEmpty &&
          (reqObj.assignedDoctorClinic ?? '').trim().isNotEmpty) {
        final clinicNameLower =
            reqObj.assignedDoctorClinic!.trim().toLowerCase();
        resolvedClinicId = _allClinics
                .where(
                    (c) => c.clinicName.trim().toLowerCase() == clinicNameLower)
                .firstOrNull
                ?.id ??
            '';
      }
      await _api.createAppointment(
        patientId: reqObj.patientId!.trim(),
        dentistId: docId,
        clinicId: resolvedClinicId,
        requestId: reqObj.id,
        date: date ?? DateTime.now().toIso8601String(),
        timeSlot: slotText,
        treatment: reqObj.problemCategory,
      );
    }

    await syncAppointmentsFromApi();
    await syncProblemRequestsFromApi();
    await syncNotificationsFromApi(role: 'Dentist');
    return {
      ...apiRes,
      'success': true,
      'message': apiRes['message']?.toString() ?? 'Consultation accepted.',
    };
  }

  /// Doctor: Accept / Confirm a Pending Appointment directly from the Doctor Dashboard
  Future<Map<String, dynamic>> acceptAppointmentByDoctor(
      String appointmentId) async {
    final index = _requests.indexWhere((r) => r.id == appointmentId);
    final assignedIndex =
        _dentistAssignedRequests.indexWhere((r) => r.id == appointmentId);

    String patientName = 'Patient';
    String patientId = '';
    String? slot;
    String? dateStr;

    if (index != -1) {
      patientName = _requests[index].patientName;
      patientId = _requests[index].patientId ?? '';
      slot = _requests[index].confirmedTimeSlot;
      dateStr = _requests[index].confirmedDate;
    }
    if (assignedIndex != -1) {
      patientName = _dentistAssignedRequests[assignedIndex].patientName;
      patientId =
          _dentistAssignedRequests[assignedIndex].patientId ?? patientId;
      slot ??= _dentistAssignedRequests[assignedIndex].confirmedTimeSlot;
      dateStr ??= _dentistAssignedRequests[assignedIndex].confirmedDate;
    }

    Map<String, dynamic> res = {'success': false};
    try {
      res = await _api.acceptAppointment(appointmentId);
      if (res['success'] != true &&
          (res['statusCode'] == 404 ||
              (res['message']?.toString().toLowerCase().contains('not found') ??
                  false))) {
        final prRes = await _api.acceptProblemRequest(
          requestId: appointmentId,
          timeSlot: slot,
          date: dateStr,
        );
        if (prRes['success'] == true) {
          res = {
            'success': true,
            'message': prRes['message'] ?? 'Appointment confirmed successfully.'
          };
        }
      }
    } catch (e) {
      debugPrint('acceptAppointmentByDoctor API notice: $e');
      return {
        'success': false,
        'message': 'Unable to confirm appointment right now.'
      };
    }

    if (res['success'] != true) {
      return {
        ...res,
        'success': false,
        'message':
            res['message']?.toString() ?? 'Failed to confirm appointment.',
      };
    }

    if (index != -1) {
      _requests[index].status = 'CONFIRMED';
    }
    if (assignedIndex != -1) {
      _dentistAssignedRequests[assignedIndex].status = 'CONFIRMED';
    }

    addNotification(
      recipientRole: 'Patient',
      recipientId: patientId.isNotEmpty ? patientId : patientName,
      title: '🎉 Appointment Confirmed',
      message:
          'Your appointment with ${currentDoctor?.name ?? "your doctor"} has been confirmed.',
    );

    await syncAppointmentsFromApi();
    await syncNotificationsFromApi(role: 'Dentist');
    await _saveToStorage();
    notifyListeners();

    return {
      'success': true,
      'message': res['message']?.toString() ??
          'Appointment confirmed for $patientName!',
      if (res['whatsappNotification'] is Map)
        'whatsappNotification':
            Map<String, dynamic>.from(res['whatsappNotification'] as Map),
    };
  }

  /// Doctor: Decline / Reject a Pending Appointment from the Doctor Dashboard
  Future<Map<String, dynamic>> rejectAppointmentByDoctor(
    String appointmentId, {
    String? reason,
  }) async {
    final index = _requests.indexWhere((r) => r.id == appointmentId);
    final assignedIndex =
        _dentistAssignedRequests.indexWhere((r) => r.id == appointmentId);

    String patientName = 'Patient';
    String patientId = '';

    if (index != -1) {
      patientName = _requests[index].patientName;
      patientId = _requests[index].patientId ?? '';
    }
    if (assignedIndex != -1) {
      patientName = _dentistAssignedRequests[assignedIndex].patientName;
      patientId =
          _dentistAssignedRequests[assignedIndex].patientId ?? patientId;
    }

    Map<String, dynamic> res = {'success': false};
    try {
      res = await _api.rejectAppointment(appointmentId, reason: reason);
    } catch (e) {
      debugPrint('rejectAppointmentByDoctor API notice: $e');
      return {
        'success': false,
        'message': 'Unable to decline appointment right now.'
      };
    }

    if (res['success'] != true) {
      return {
        ...res,
        'success': false,
        'message':
            res['message']?.toString() ?? 'Failed to decline appointment.',
      };
    }

    if (index != -1) {
      _requests[index].status = 'REJECTED';
    }
    if (assignedIndex != -1) {
      _dentistAssignedRequests[assignedIndex].status = 'REJECTED';
    }

    addNotification(
      recipientRole: 'Patient',
      recipientId: patientId.isNotEmpty ? patientId : patientName,
      title: '❌ Appointment Declined',
      message: reason != null && reason.trim().isNotEmpty
          ? 'Your appointment request was declined: $reason'
          : 'Your appointment request was declined by the doctor.',
    );

    await syncAppointmentsFromApi();
    await syncNotificationsFromApi(role: 'Dentist');
    await _saveToStorage();
    notifyListeners();

    return {
      'success': true,
      'message': res['message']?.toString() ??
          'Appointment declined for $patientName.',
    };
  }

  Future<Map<String, dynamic>> declineReferralByDentist(
    String requestId, {
    String? reason,
  }) async {
    final res = await _api.declineProblemRequest(requestId, reason: reason);
    if (res['success'] != true) {
      return {
        'success': false,
        'statusCode': res['statusCode'],
        'message': res['message']?.toString() ??
            'Failed to decline consultation request.',
      };
    }

    String oldDocName = currentDoctor?.name ?? 'Doctor';
    String pName = 'Patient';

    final index = _requests
        .indexWhere((r) => r.id == requestId || r.id.contains(requestId));
    if (index != -1) {
      final req = _requests[index];
      oldDocName = req.assignedDoctorName ?? oldDocName;
      pName = req.patientName;
      req.status = 'Pending Admin Review';
      req.assignedDoctorId = null;
      req.assignedDoctorName = null;
      req.adminNotes = reason != null && reason.trim().isNotEmpty
          ? 'Declined by $oldDocName: ${reason.trim()}. Returned to pending review pool.'
          : 'Declined by $oldDocName. Returned to pending review pool.';
    }

    final assignedIndex = _dentistAssignedRequests
        .indexWhere((r) => r.id == requestId || r.id.contains(requestId));
    if (assignedIndex != -1) {
      final req = _dentistAssignedRequests[assignedIndex];
      oldDocName = req.assignedDoctorName ?? oldDocName;
      pName = req.patientName;
      _dentistAssignedRequests.removeAt(assignedIndex);
    }

    // Mirror server notification in local cache for immediate feedback
    addNotification(
      recipientRole: 'Admin',
      recipientId: 'ALL_ADMINS',
      title: '⚠️ Doctor Declined Referral',
      message:
          '$oldDocName declined consultation for $pName. Returned to admin pool.',
    );

    await _saveToStorage();
    notifyListeners();

    return {
      'success': true,
      'message': res['message']?.toString() ??
          'Consultation request declined and returned to admin pool.',
      'request': res['request'],
    };
  }

  void updateRequestStatus(String requestId, String newStatus) {
    final index = _requests.indexWhere((r) => r.id == requestId);
    if (index != -1) {
      _requests[index].status = newStatus;
      _saveToStorage();
      notifyListeners();
    }
  }

  Future<bool> deleteDoctor(String doctorId) async {
    final cleanId = doctorId.trim();
    if (cleanId.isEmpty) return false;
    bool ok = false;
    try {
      ok = await _api.deleteDoctor(cleanId);
    } catch (e) {
      debugPrint('PatientProblemService deleteDoctor error: $e');
      return false;
    }
    if (!ok) {
      return false;
    }
    _allDoctors.removeWhere((d) => d.id == cleanId || d.userId == cleanId);
    if (currentDoctor?.id == cleanId || currentDoctor?.userId == cleanId) {
      currentDoctor = _allDoctors.firstOrNull;
    }
    _saveToStorage();
    notifyListeners();
    return true;
  }

  void removeDoctor(String doctorId) {
    deleteDoctor(doctorId);
  }

  void removePatient(String email) {
    if (currentPatient.email == email) {
      currentPatient = PatientProfile();
    }
    _requests.removeWhere((r) => r.patientName == currentPatient.name);
    _saveToStorage();
    notifyListeners();
  }

  DoctorModel registerDoctor({
    String id = '',
    String userId = '',
    String clinicId = '',
    required String name,
    required String email,
    required String phone,
    String personalPhone = '',
    String personalPhoneCountryCode = '+91',
    String clinicPhone = '',
    String clinicPhoneCountryCode = '+91',
    bool useSameContactNumber = false,
    bool canViewPersonalPhone = false,
    required String licenseNumber,
    required String specialty,
    required String clinicName,
    required int experienceYears,
    String password = 'Password123!',
    String qualification = '',
    String consultationFee = '',
    String bio = '',
    String status = 'Available',
    String verificationStatus = '',
    Uint8List? photoBytes,
    String? profileImageUrl,
    String clinicAddress = '',
    String state = '',
    String city = '',
    String pincode = '',
    double? latitude,
    double? longitude,
    List<String>? languages,
    bool skipApiRegister = false,
    bool setAsCurrentDoctor = true,
  }) {
    final cleanEmail = DoctorModel.sanitizeDisplayEmail(email);
    if (photoBytes != null && cleanEmail.isNotEmpty) {
      _userPhotoCache[cleanEmail.toLowerCase()] = photoBytes;
    }
    final cachedPhoto = photoBytes ??
        (cleanEmail.isNotEmpty
            ? _userPhotoCache[cleanEmail.toLowerCase()]
            : null);

    final formattedName =
        name.trim().startsWith('Dr.') ? name.trim() : 'Dr. ${name.trim()}';
    final rawLic = licenseNumber.trim();
    final cleanLicense = (rawLic.isEmpty ||
            rawLic.toLowerCase() == 'med-lic-reg' ||
            rawLic.toLowerCase() == 'med-lic-registered')
        ? ''
        : rawLic;
    final cleanClinic = clinicName.trim();
    final cleanSpecialty =
        specialty.trim().isEmpty ? 'General Medicine' : specialty.trim();
    final cleanQual = qualification.trim().isEmpty
        ? MedicalSpecialtyModel.getDefaultQualificationForSpecialty(
            cleanSpecialty)
        : qualification.trim();
    final cleanAddress = clinicAddress.trim();
    final cleanCity = city.trim();
    final cleanPincode = pincode.trim();
    final cleanPhone = phone.trim();
    final phoneDigits = cleanPhone.replaceAll(RegExp(r'\D'), '');
    final phoneLast10 = phoneDigits.length >= 10
        ? phoneDigits.substring(phoneDigits.length - 10)
        : phoneDigits;
    final doctorLangs = (languages != null && languages.isNotEmpty)
        ? languages
        : const ['English'];

    final existingDoc = _allDoctors.firstWhere(
      (d) {
        if (id.trim().isNotEmpty &&
            (d.id == id.trim() || d.userId == id.trim())) {
          return true;
        }
        if (userId.trim().isNotEmpty &&
            (d.userId == userId.trim() || d.id == userId.trim())) {
          return true;
        }
        if (cleanEmail.isNotEmpty &&
            d.email.trim().toLowerCase() == cleanEmail.toLowerCase()) {
          return true;
        }
        if (phoneLast10.length >= 10) {
          final dDigits = d.phone.replaceAll(RegExp(r'\D'), '');
          final dLast10 = dDigits.length >= 10
              ? dDigits.substring(dDigits.length - 10)
              : dDigits;
          if (dLast10 == phoneLast10) return true;
        }
        return false;
      },
      orElse: () => DoctorModel(
          id: '',
          name: '',
          specialty: '',
          qualification: '',
          experienceYears: 0,
          rating: 0,
          reviewCount: 0,
          clinicName: '',
          phone: '',
          email: '',
          status: '',
          nextAvailableSlots: [],
          consultationFee: ''),
    );
    final doctorId = existingDoc.id.isNotEmpty
        ? existingDoc.id
        : (id.trim().isNotEmpty
            ? id.trim()
            : 'DOC-${DateTime.now().microsecondsSinceEpoch}-${_allDoctors.length + 1}');
    final doctorUserId = userId.trim().isNotEmpty
        ? userId.trim()
        : (existingDoc.userId.isNotEmpty ? existingDoc.userId : id.trim());
    final resolvedClinicId = clinicId.trim().isNotEmpty
        ? clinicId.trim()
        : (_allClinics
                .where((c) =>
                    cleanClinic.isNotEmpty &&
                    c.clinicName.trim().toLowerCase() ==
                        cleanClinic.toLowerCase())
                .map((c) => c.id)
                .firstOrNull ??
            '');

    final newDoctor = DoctorModel(
      id: doctorId,
      userId: doctorUserId,
      clinicId: resolvedClinicId,
      name: formattedName.isEmpty
          ? (cleanEmail.isNotEmpty ? cleanEmail : 'Doctor')
          : formattedName,
      specialty: cleanSpecialty,
      qualification: cleanQual,
      experienceYears: experienceYears <= 0 ? 5 : experienceYears,
      rating: 5.0,
      reviewCount: 1,
      clinicName: cleanClinic,
      phone: cleanPhone,
      personalPhone: personalPhone.trim(),
      personalPhoneCountryCode: personalPhoneCountryCode.trim().isNotEmpty
          ? personalPhoneCountryCode.trim()
          : '+91',
      clinicPhone: clinicPhone.trim(),
      clinicPhoneCountryCode: clinicPhoneCountryCode.trim().isNotEmpty
          ? clinicPhoneCountryCode.trim()
          : '+91',
      useSameContactNumber: useSameContactNumber,
      canViewPersonalPhone:
          canViewPersonalPhone || personalPhone.trim().isNotEmpty,
      email: cleanEmail,
      status: status.trim().isNotEmpty
          ? status.trim()
          : (existingDoc.status.isNotEmpty ? existingDoc.status : 'Available'),
      verificationStatus: verificationStatus.trim().isNotEmpty
          ? verificationStatus.trim()
          : (existingDoc.verificationStatus.isNotEmpty
              ? existingDoc.verificationStatus
              : 'PENDING_VERIFICATION'),
      nextAvailableSlots: existingDoc.nextAvailableSlots,
      consultationFee: consultationFee.trim(),
      licenseNumber: cleanLicense,
      photoBytes: cachedPhoto,
      profileImageUrl:
          (profileImageUrl != null && profileImageUrl.trim().isNotEmpty)
              ? profileImageUrl.trim()
              : existingDoc.profileImageUrl,
      clinicAddress: cleanAddress,
      city: cleanCity,
      state: state.trim(),
      pincode: cleanPincode,
      bio: bio.trim(),
      latitude: latitude,
      longitude: longitude,
      languages: doctorLangs,
    );

    final matchIdx = _allDoctors.indexWhere((d) =>
        (newDoctor.id.isNotEmpty && d.id == newDoctor.id) ||
        (newDoctor.email.isNotEmpty &&
            d.email.toLowerCase() == newDoctor.email.toLowerCase()) ||
        (phoneLast10.length >= 10 &&
            d.phone.replaceAll(RegExp(r'\D'), '').endsWith(phoneLast10)));
    if (matchIdx == -1) {
      _allDoctors.insert(0, newDoctor);
    } else {
      _allDoctors[matchIdx] = newDoctor;
    }

    if (setAsCurrentDoctor) {
      if (currentDoctor?.id != newDoctor.id ||
          (newDoctor.email.isNotEmpty &&
              currentDoctor?.email.toLowerCase() !=
                  newDoctor.email.toLowerCase())) {
        _dentistAssignedRequests.clear();
        _doctorReceivedPatientReferrals.clear();
        _doctorOwnedPatients.clear();
        _doctorOwnedPatientsOwnerId = '';
        _doctorFavouriteDoctors.clear();
        _doctorFavouriteDoctorIds.clear();
        _doctorFavouriteDoctorsOwnerId = '';
        _doctorSharedRecords.clear();
        _adminPatientReferrals.clear();
      }
      currentDoctor = newDoctor;
    }

    if (cleanClinic.isNotEmpty &&
        !_allClinics.any((c) =>
            c.clinicName.trim().toLowerCase() == cleanClinic.toLowerCase())) {
      _allClinics.insert(
        0,
        ClinicModel(
          id: resolvedClinicId.isNotEmpty
              ? resolvedClinicId
              : 'CLN-${DateTime.now().millisecondsSinceEpoch}',
          clinicName: cleanClinic,
          location: cleanAddress.isNotEmpty
              ? (cleanCity.isNotEmpty
                  ? '$cleanAddress, $cleanCity'
                  : cleanAddress)
              : cleanCity,
          verified: true,
          services: [cleanSpecialty, 'General Consultation'],
        ),
      );
    }

    _saveToStorage();
    notifyListeners();

    // End-to-end Real-Time Persistence into Supabase ('users', 'clinics', 'dentists')
    if (!skipApiRegister) {
      ApiService()
          .registerUser(
        name: formattedName,
        email: cleanEmail.isEmpty ? null : cleanEmail,
        password: password.trim().isEmpty ? 'Password123!' : password.trim(),
        phone: cleanPhone.isEmpty
            ? '+91${DateTime.now().millisecondsSinceEpoch.toString().substring(3)}'
            : cleanPhone,
        role: 'Dentist',
        specialty: cleanSpecialty,
        licenseNumber: cleanLicense.isEmpty ? null : cleanLicense,
        clinicId: resolvedClinicId.isNotEmpty ? resolvedClinicId : null,
        clinicName: cleanClinic,
        clinicAddress: cleanAddress,
        state: state.trim().isEmpty ? null : state.trim(),
        latitude: latitude,
        longitude: longitude,
        consultationFee:
            consultationFee.trim().isEmpty ? null : consultationFee.trim(),
        bio: bio.trim().isEmpty ? null : bio.trim(),
        location: cleanAddress,
        city: cleanCity,
        pincode: cleanPincode,
        qualification: cleanQual,
        experienceYears: experienceYears <= 0 ? 5 : experienceYears,
        languages: doctorLangs,
      )
          .then((res) async {
        if (res['success'] == true) {
          await syncClinicsFromApi();
          await syncDoctorsFromApi();
        }
      }).catchError((e) {
        debugPrint('Error syncing registered doctor/clinic to Supabase: $e');
      });
    }

    return newDoctor;
  }

  /// Registers a Doctor through Express/Supabase FIRST and only adds to local memory/storage on backend success.
  Future<Map<String, dynamic>> registerDoctorWithPersistence({
    required String name,
    required String email,
    required String phone,
    String licenseNumber = '',
    required String specialty,
    String qualification = '',
    String clinicId = '',
    String clinicName = '',
    int experienceYears = 5,
    String consultationFee = '',
    String bio = '',
    String city = '',
    String pincode = '',
    String state = '',
    String clinicAddress = '',
    double? latitude,
    double? longitude,
    List<String> languages = const ['English'],
    bool setAsCurrentDoctor = false,
  }) async {
    final cleanName = name.trim();
    final formattedName =
        cleanName.startsWith('Dr.') || cleanName.startsWith('Dr ')
            ? cleanName
            : 'Dr. $cleanName';
    final cleanEmail = email.trim();
    final cleanPhone = phone.trim();
    final cleanQual = qualification.trim().isEmpty
        ? MedicalSpecialtyModel.getDefaultQualificationForSpecialty(specialty)
        : qualification.trim();

    final res = await _api.registerUser(
      name: formattedName,
      email: cleanEmail.isEmpty ? null : cleanEmail,
      password: 'Password123!',
      phone: cleanPhone,
      role: 'Dentist',
      specialty: specialty.trim(),
      licenseNumber: licenseNumber.trim().isEmpty ? null : licenseNumber.trim(),
      clinicId: clinicId.trim().isEmpty ? null : clinicId.trim(),
      clinicName: clinicName.trim(),
      clinicAddress: clinicAddress.trim(),
      state: state.trim().isEmpty ? null : state.trim(),
      latitude: latitude,
      longitude: longitude,
      consultationFee:
          consultationFee.trim().isEmpty ? null : consultationFee.trim(),
      bio: bio.trim().isEmpty ? null : bio.trim(),
      location: clinicAddress.trim(),
      city: city.trim(),
      pincode: pincode.trim(),
      qualification: cleanQual,
      experienceYears: experienceYears <= 0 ? 5 : experienceYears,
      languages: languages.isNotEmpty ? languages : const ['English'],
    );

    if (res['success'] != true) {
      return {
        'success': false,
        'message': res['message']?.toString() ?? 'Failed to register doctor.',
        if (res['code'] != null) 'code': res['code'],
      };
    }

    final regUser = res['user'] is Map
        ? Map<String, dynamic>.from(res['user'] as Map)
        : const <String, dynamic>{};
    final regDoc = res['doctor'] is Map
        ? Map<String, dynamic>.from(res['doctor'] as Map)
        : const <String, dynamic>{};
    final docId = (regDoc['id'] ?? regUser['dentistId'] ?? regUser['id'] ?? '')
        .toString()
        .trim();
    final userId =
        (regDoc['user_id'] ?? regDoc['userId'] ?? regUser['id'] ?? '')
            .toString()
            .trim();
    final resolvedClinicId =
        (regDoc['clinic_id'] ?? regUser['clinicId'] ?? clinicId)
            .toString()
            .trim();

    final doctor = registerDoctor(
      id: docId,
      userId: userId,
      name: formattedName,
      email: (regUser['email'] ?? cleanEmail).toString().trim(),
      phone: cleanPhone,
      licenseNumber: licenseNumber.trim(),
      specialty: specialty.trim(),
      qualification: cleanQual,
      clinicId: resolvedClinicId,
      clinicName: clinicName.trim(),
      experienceYears: experienceYears <= 0 ? 5 : experienceYears,
      consultationFee: consultationFee.trim(),
      bio: bio.trim(),
      city: city.trim(),
      pincode: pincode.trim(),
      state: state.trim(),
      clinicAddress: clinicAddress.trim(),
      latitude: latitude,
      longitude: longitude,
      languages: languages,
      verificationStatus: (regDoc['verification_status'] ??
              regUser['verificationStatus'] ??
              'PENDING_VERIFICATION')
          .toString(),
      setAsCurrentDoctor: setAsCurrentDoctor,
      skipApiRegister: true,
    );

    await syncClinicsFromApi();
    await syncDoctorsFromApi(adminView: isAdminMode);

    return {
      'success': true,
      'doctor': doctor,
      'message':
          res['message']?.toString() ?? 'Doctor registered successfully.',
    };
  }

  /// Awaited Clinic Dashboard doctor registration & Supabase persistence (supports multiple doctors per clinic)
  Future<Map<String, dynamic>> addDoctorToClinicAndPersist({
    ClinicModel? clinic,
    required String clinicName,
    required String name,
    required String phone,
    String email = '',
    required String specialty,
    String qualification = '',
    int experienceYears = 5,
    String licenseNumber = '',
    String consultationFee = '',
    String bio = '',
    String city = '',
    String pincode = '',
    List<String>? languages,
  }) async {
    final cleanSpecialty =
        specialty.trim().isEmpty ? 'General Medicine' : specialty.trim();
    final cleanQual = qualification.trim().isEmpty
        ? MedicalSpecialtyModel.getDefaultQualificationForSpecialty(
            cleanSpecialty)
        : qualification.trim();
    final targetClinic =
        clinic ?? resolveClinic(explicitClinicName: clinicName);
    final resolvedClinicId = targetClinic?.id ?? '';
    final resolvedClinicName =
        (targetClinic?.clinicName.trim().isNotEmpty == true)
            ? targetClinic!.clinicName.trim()
            : clinicName.trim();

    final res = await ApiService().addClinicDoctorApi(
      clinicId: resolvedClinicId,
      clinicName: resolvedClinicName,
      name: name.trim(),
      phone: phone.trim(),
      email: email.trim().isEmpty ? null : email.trim(),
      specialty: cleanSpecialty,
      qualification: cleanQual,
      experienceYears: experienceYears,
      licenseNumber: licenseNumber.trim().isEmpty ? null : licenseNumber.trim(),
      consultationFee:
          consultationFee.trim().isEmpty ? null : consultationFee.trim(),
      bio: bio.trim().isEmpty ? null : bio.trim(),
      city: city.trim().isEmpty ? null : city.trim(),
      pincode: pincode.trim().isEmpty ? null : pincode.trim(),
      languages: languages,
    );

    if (res['success'] == true) {
      await syncClinicsFromApi();
      await syncDoctorsFromApi(includeUnavailable: true);
      if (targetClinic != null) {
        await fetchClinicDoctors(targetClinic);
      }
      final rawDoc = res['doctor'];
      DoctorModel? parsed;
      if (rawDoc is Map) {
        parsed = DoctorModel.fromJson(Map<String, dynamic>.from(rawDoc));
      }
      return {
        'success': true,
        'doctor': parsed,
        'message': res['message'] ?? 'Doctor added to clinic successfully.',
      };
    }

    return {
      'success': false,
      'message':
          (res['message'] ?? 'Failed to add doctor to clinic.').toString(),
    };
  }

  DoctorModel? getReferringDoctorForPatient([String? patientId]) {
    // 1. Look in patient's assigned requests
    for (final req in _requests) {
      if (req.assignedDoctorId != null && req.assignedDoctorId!.isNotEmpty) {
        final doc = _allDoctors.firstWhere(
          (d) =>
              d.id == req.assignedDoctorId ||
              d.userId == req.assignedDoctorId ||
              (d.name.isNotEmpty &&
                  req.assignedDoctorName != null &&
                  req.assignedDoctorName!
                      .contains(d.name.replaceAll('Dr. ', '').trim())),
          orElse: () => DoctorModel(
              id: '',
              name: '',
              specialty: '',
              qualification: '',
              experienceYears: 0,
              rating: 0,
              reviewCount: 0,
              clinicName: '',
              phone: '',
              email: '',
              status: '',
              nextAvailableSlots: [],
              consultationFee: ''),
        );
        if (doc.id.isNotEmpty && doc.name.isNotEmpty) {
          return doc;
        }
      }
    }
    // 2. Return highest rated doctor or first available
    if (_allDoctors.isNotEmpty) {
      return _allDoctors.first;
    }
    return null;
  }

  void updateDoctorFeeAndSlots({
    required String doctorId,
    required String consultationFee,
    required String availableSlot,
    Map<String, String>? procedureFees,
  }) {
    final index = _allDoctors.indexWhere((d) => d.id == doctorId);
    if (index != -1) {
      final oldDoc = _allDoctors[index];
      final updatedDoc = DoctorModel(
        id: oldDoc.id,
        name: oldDoc.name,
        specialty: oldDoc.specialty,
        qualification: oldDoc.qualification,
        experienceYears: oldDoc.experienceYears,
        rating: oldDoc.rating,
        reviewCount: oldDoc.reviewCount,
        clinicName: oldDoc.clinicName,
        phone: oldDoc.phone,
        email: oldDoc.email,
        status: oldDoc.status,
        nextAvailableSlots: [
          availableSlot,
          ...oldDoc.nextAvailableSlots.skip(1)
        ],
        consultationFee: consultationFee,
        licenseNumber: oldDoc.licenseNumber,
        photoBytes: oldDoc.photoBytes,
        clinicAddress: oldDoc.clinicAddress,
        procedureFees: procedureFees ?? oldDoc.procedureFees,
      );

      _allDoctors[index] = updatedDoc;
      if (currentDoctor?.id == doctorId || currentDoctor == null) {
        currentDoctor = updatedDoc;
      }
      _saveToStorage();
      notifyListeners();
    }
  }

  Future<void> resetToFreshState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('dentaguru_patient_profile');
      await prefs.remove('dentaguru_current_doctor');
      await prefs.remove('dentaguru_requests');
      await prefs.remove('dentaguru_all_doctors');
      await prefs.remove('dentaguru_medical_records');

      currentPatient = PatientProfile();
      _myDoctorIds.clear();
      _myDoctorProfiles.clear();
      _myDoctorsOwnerPatientId = '';
      _myDoctorsMutationEpoch++;
      _myClinicIds.clear();
      _myClinicsOwnerPatientId = '';
      _myClinicsMutationEpoch++;
      currentDoctor = null;
      _requests.clear();
      _allDoctors.clear();
      _medicalRecords.clear();
      _myReferrals.clear();
      _adminReferrals.clear();
      notifyListeners();
    } catch (e) {
      debugPrint('Reset error: $e');
    }
  }

  // ─────────────────────────────────────────────
  // REFERRAL STATE & SYNC METHODS
  // ─────────────────────────────────────────────
  List<ReferralItem> _myReferrals = [];
  ReferralStats _myReferralStats = ReferralStats();
  String _myReferralCode = '';
  List<ReferralItem> _adminReferrals = [];
  AdminReferralAnalytics _adminReferralAnalytics = AdminReferralAnalytics();

  // Complete Patient -> Patient -> Doctor Referrals
  final List<PatientReferral> _myCreatedPatientReferrals = [];
  final List<PatientReferral> _doctorReceivedPatientReferrals = [];
  String _doctorReceivedReferralsOwnerId = '';
  final List<PatientReferral> _receivedForMePatientReferrals = [];
  final List<PatientReferral> _clinicPatientReferrals = [];
  String _clinicReferralsOwnerId = '';
  String _clinicReferralsOwnerName = '';
  List<PatientReferral> _adminPatientReferrals = [];

  List<ReferralItem> get myReferrals => _myReferrals;
  ReferralStats get myReferralStats => _myReferralStats;
  String get myReferralCode => _myReferralCode.isNotEmpty
      ? _myReferralCode
      : 'DG-${(currentPatient.name.isNotEmpty ? currentPatient.name.substring(0, currentPatient.name.length >= 3 ? 3 : currentPatient.name.length).toUpperCase() : "PAT")}${currentPatient.phone.isNotEmpty && currentPatient.phone.length >= 4 ? currentPatient.phone.substring(currentPatient.phone.length - 4) : "2026"}';
  List<ReferralItem> get adminReferrals => _adminReferrals;
  List<PatientReferral> get adminPatientReferrals =>
      List.unmodifiable(_adminPatientReferrals);
  AdminReferralAnalytics get adminReferralAnalytics => _adminReferralAnalytics;

  void addTestAdminPatientReferral(PatientReferral ref) {
    _adminPatientReferrals.removeWhere((r) => r.id == ref.id);
    _adminPatientReferrals.add(ref);
    notifyListeners();
  }

  void addTestDoctorReceivedReferral(PatientReferral ref) {
    final strictIds = _currentDoctorStrictIds();
    if (_doctorReceivedReferralsOwnerId.isEmpty && strictIds.isNotEmpty) {
      _doctorReceivedReferralsOwnerId = strictIds.first;
    }
    _doctorReceivedPatientReferrals.removeWhere((r) => r.id == ref.id);
    _doctorReceivedPatientReferrals.add(ref);
    notifyListeners();
  }

  void addTestClinicPatientReferral(PatientReferral ref) {
    _clinicPatientReferrals.removeWhere((r) => r.id == ref.id);
    _clinicPatientReferrals.add(ref);
    notifyListeners();
  }

  void addTestPatientReferral(PatientReferral ref, {bool asReceived = true}) {
    if (asReceived) {
      _receivedForMePatientReferrals.removeWhere((r) => r.id == ref.id);
      _receivedForMePatientReferrals.add(ref);
    } else {
      _myCreatedPatientReferrals.removeWhere((r) => r.id == ref.id);
      _myCreatedPatientReferrals.add(ref);
    }
    notifyListeners();
  }

  List<PatientReferral> get myCreatedPatientReferrals =>
      List.unmodifiable(_myCreatedPatientReferrals);

  /// Strictly scoped to referrals assigned to the currently authenticated receiving specialist doctor ONLY.
  List<PatientReferral> get doctorReceivedPatientReferrals {
    final strictIds = _currentDoctorStrictIds();
    if (strictIds.isEmpty) {
      return const [];
    }
    if (_doctorReceivedReferralsOwnerId.isNotEmpty &&
        !strictIds.contains(_doctorReceivedReferralsOwnerId)) {
      return const [];
    }
    return List.unmodifiable(
      _doctorReceivedPatientReferrals.where((ref) {
        final targetDocId = ref.doctorId.trim();
        return targetDocId.isNotEmpty && strictIds.contains(targetDocId);
      }),
    );
  }

  List<PatientReferral> get receivedForMePatientReferrals =>
      List.unmodifiable(_receivedForMePatientReferrals);
  List<PatientReferral> get clinicPatientReferrals =>
      List.unmodifiable(_clinicPatientReferrals);

  /// Sync Referrals routed to doctors of the logged-in clinic (Strict Multi-Clinic Isolation)
  Future<void> syncClinicReferralsFromApi(
      {String? clinicId, String? clinicName}) async {
    try {
      final sess = SessionService().currentSession;
      final resolvedClinic = resolveClinic(explicitClinicName: clinicName);
      final effectiveId = (clinicId != null && clinicId.trim().isNotEmpty)
          ? clinicId.trim()
          : (resolvedClinic?.id.isNotEmpty == true
              ? resolvedClinic!.id
              : (_authenticatedClinicId.isNotEmpty
                  ? _authenticatedClinicId
                  : (sess?.userId ?? '')));
      final effectiveName = (clinicName != null && clinicName.trim().isNotEmpty)
          ? clinicName.trim()
          : (resolvedClinic?.clinicName.isNotEmpty == true
              ? resolvedClinic!.clinicName
              : _authenticatedClinicName);

      if (effectiveId.isEmpty && effectiveName.isEmpty) return;

      final rawList = await ApiService().fetchClinicPatientReferrals(
        clinicId: effectiveId,
        clinicName: effectiveName,
      );
      final Map<String, PatientReferral> parsedMap = {};
      for (final r in rawList) {
        if (r is! Map) continue;
        try {
          final pref = PatientReferral.fromJson(Map<String, dynamic>.from(r));
          if (pref.id.isNotEmpty) parsedMap[pref.id] = pref;
        } catch (_) {}
      }
      _clinicPatientReferrals
        ..clear()
        ..addAll(parsedMap.values);
      _clinicReferralsOwnerId = effectiveId.trim().toLowerCase();
      _clinicReferralsOwnerName = effectiveName.trim().toLowerCase();
      notifyListeners();
    } catch (e) {
      debugPrint('Error in syncClinicReferralsFromApi: $e');
    }
  }

  /// Resolves the canonical owner ID set for sent referrals.
  /// For Doctor sessions, `SessionService.userId` holds `dentists.id` while
  /// `referrals.referrer_patient_id` stores `users.id` — so both must be included.
  Set<String> resolveSentReferralOwnerIds([String? explicitUserId]) {
    final ids = <String>{};
    if (explicitUserId != null && explicitUserId.trim().isNotEmpty) {
      ids.add(explicitUserId.trim());
    }
    final sess = SessionService().currentSession;
    if (sess != null) {
      if (sess.userId.trim().isNotEmpty) ids.add(sess.userId.trim());
      for (final key in const ['userId', 'accountUserId', 'user_id', 'dentistId', 'doctorId']) {
        final v = (sess.metadata[key] ?? '').toString().trim();
        if (v.isNotEmpty) ids.add(v);
      }
    }
    final doc = currentDoctor;
    if (doc != null) {
      if (doc.userId.trim().isNotEmpty) ids.add(doc.userId.trim());
      if (doc.id.trim().isNotEmpty) ids.add(doc.id.trim());
    }
    if (currentPatient.id.trim().isNotEmpty) {
      ids.add(currentPatient.id.trim());
    }
    final authUid = (SupabaseService.safeCurrentUser?.id ?? '').trim();
    if (authUid.isNotEmpty) ids.add(authUid);
    return ids;
  }

  /// Sync Patient Referrals created by or received for the logged-in user
  Future<void> syncReferralsFromApi({String? overrideUserId}) async {
    try {
      final authUser = SupabaseService.safeCurrentUser;
      final sess = SessionService().currentSession;
      final doc = currentDoctor;
      final metaAccountUserId = (sess?.metadata['accountUserId'] ??
              sess?.metadata['userId'] ??
              sess?.metadata['user_id'] ??
              '')
          .toString()
          .trim();
      final isDoctorRole = _isDentistMode ||
          (sess?.role.trim().toLowerCase() == 'dentist') ||
          (sess?.role.trim().toLowerCase() == 'doctor');
      final userId = overrideUserId ??
          (isDoctorRole
              ? (doc != null && doc.userId.trim().isNotEmpty
                  ? doc.userId.trim()
                  : (metaAccountUserId.isNotEmpty
                      ? metaAccountUserId
                      : (sess != null && sess.userId.trim().isNotEmpty
                          ? sess.userId.trim()
                          : (doc?.id.trim().isNotEmpty == true
                              ? doc!.id.trim()
                              : authUser?.id))))
              : (sess != null && sess.userId.trim().isNotEmpty
                  ? sess.userId.trim()
                  : (currentPatient.id.isNotEmpty
                      ? currentPatient.id
                      : (doc != null && doc.userId.isNotEmpty
                          ? doc.userId
                          : authUser?.id))));
      final phone = currentPatient.phone.isNotEmpty
          ? currentPatient.phone
          : (doc != null && doc.phone.isNotEmpty
              ? doc.phone
              : (sess?.phone ?? ''));
      final code = myReferralCode;

      _isSyncingMyReferrals = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_isSyncingMyReferrals) notifyListeners();
      });

      // 1. Fetch organic invites & patient/doctor sent referrals in parallel
      final ownerIds = resolveSentReferralOwnerIds(userId);
      final organicFuture = isDoctorRole
          ? Future<Map<String, dynamic>>.value(const {})
          : ApiService().fetchMyReferrals(
              userId: userId, userPhone: phone, referralCode: code);
      final patientRefsFuture =
          ApiService().fetchMyPatientReferrals(userId: userId);
      final receivedFuture = ApiService().fetchReceivedPatientReferrals(
          patientId: userId, patientPhone: phone);

      final res = await organicFuture;
      if (res['success'] == true) {
        if (res['referralCode'] != null &&
            res['referralCode'].toString().isNotEmpty) {
          _myReferralCode = res['referralCode'].toString();
        }
        if (res['stats'] != null) {
          _myReferralStats =
              ReferralStats.fromJson(Map<String, dynamic>.from(res['stats']));
        }
        if (res['referrals'] is List) {
          _myReferrals = (res['referrals'] as List)
              .map((r) => ReferralItem.fromJson(Map<String, dynamic>.from(r)))
              .toList();
        }
      }

      // 2. Fetch Patient/Doctor Referrals created by this user
      final rawPatientRefs = await patientRefsFuture;
      final fetchOk = ApiService().lastFetchMyPatientReferralsSucceeded;
      _isSyncingMyReferrals = false;
      if (fetchOk) {
        _hasSyncedMyReferrals = true;
        _myReferralsSyncError = null;
        final Map<String, PatientReferral> createdMap = {};
        for (final r in rawPatientRefs) {
          try {
            final pref = PatientReferral.fromJson(Map<String, dynamic>.from(r));
            final refOwner = pref.referrerPatientId.trim();
            if (ownerIds.isNotEmpty &&
                refOwner.isNotEmpty &&
                !ownerIds.contains(refOwner)) {
              continue;
            }
            final key = pref.id.isNotEmpty
                ? pref.id
                : '${pref.referredPatientMobile}_${pref.doctorId}';
            createdMap[key] = pref;
          } catch (_) {}
        }
        final sorted = createdMap.values.toList()
          ..sort((a, b) => b.referralDate.compareTo(a.referralDate));
        _myCreatedPatientReferrals
          ..clear()
          ..addAll(sorted);
      } else {
        _myReferralsSyncError =
            'Unable to refresh sent referrals. Please try again.';
      }

      // 3. Fetch referrals where this user is the referred patient
      final rawReceived = await receivedFuture;
      final Map<String, PatientReferral> receivedMap = {};
      for (final r in rawReceived) {
        try {
          final pref = PatientReferral.fromJson(Map<String, dynamic>.from(r));
          final key = pref.id.isNotEmpty
              ? pref.id
              : '${pref.referredPatientMobile}_${pref.doctorId}';
          receivedMap[key] = pref;
        } catch (_) {}
      }
      _receivedForMePatientReferrals
        ..clear()
        ..addAll(receivedMap.values);

      notifyListeners();
    } catch (e) {
      _isSyncingMyReferrals = false;
      _myReferralsSyncError =
          'Unable to load sent referrals. Please try again.';
      debugPrint('Error in syncReferralsFromApi: $e');
      notifyListeners();
    }
  }

  Set<String> _currentDoctorStrictIds([String? explicitDoctorId]) {
    final authUser = SupabaseService.safeCurrentUser;
    final sess = SessionService().currentSession;
    final sessRoleLower = (sess?.role ?? '').trim().toLowerCase();
    final hasDoctorSession = sess != null &&
        sess.userId.trim().isNotEmpty &&
        (sessRoleLower == 'dentist' || sessRoleLower == 'doctor');

    final doc = currentDoctor;
    final doctorIds = <String>{};

    if (explicitDoctorId != null && explicitDoctorId.trim().isNotEmpty) {
      doctorIds.add(explicitDoctorId.trim());
    }

    if (hasDoctorSession) {
      // Authoritative source: the authenticated session (never mix stale currentDoctor or stale Supabase user from another doctor!)
      doctorIds.add(sess.userId.trim());
      final metaDentistId =
          (sess.metadata['dentistId'] ?? '').toString().trim();
      final metaUserId = (sess.metadata['userId'] ?? '').toString().trim();
      if (metaDentistId.isNotEmpty) doctorIds.add(metaDentistId);
      if (metaUserId.isNotEmpty) doctorIds.add(metaUserId);

      // Include currentDoctor IDs ONLY if currentDoctor matches this authenticated session
      if (doc != null) {
        final docEmail = doc.email.trim().toLowerCase();
        final sessEmail = (sess.email ?? '').trim().toLowerCase();
        final matchesSession =
            (doc.id.trim().isNotEmpty && doctorIds.contains(doc.id.trim())) ||
                (doc.userId.trim().isNotEmpty &&
                    doctorIds.contains(doc.userId.trim())) ||
                (sessEmail.isNotEmpty &&
                    docEmail.isNotEmpty &&
                    docEmail == sessEmail);
        if (matchesSession) {
          if (doc.id.trim().isNotEmpty) doctorIds.add(doc.id.trim());
          if (doc.userId.trim().isNotEmpty) doctorIds.add(doc.userId.trim());
        }
      }
    } else {
      if (doc?.id != null && doc!.id.trim().isNotEmpty) {
        doctorIds.add(doc.id.trim());
      }
      if (doc?.userId != null && doc!.userId.trim().isNotEmpty) {
        doctorIds.add(doc.userId.trim());
      }
      if (sess?.metadata['dentistId'] != null &&
          sess!.metadata['dentistId'].toString().trim().isNotEmpty) {
        doctorIds.add(sess.metadata['dentistId'].toString().trim());
      }
      if (sess?.metadata['userId'] != null &&
          sess!.metadata['userId'].toString().trim().isNotEmpty) {
        doctorIds.add(sess.metadata['userId'].toString().trim());
      }
      if (sess?.userId != null && sess!.userId.trim().isNotEmpty) {
        doctorIds.add(sess.userId.trim());
      }
      if (doctorIds.isEmpty &&
          authUser?.id != null &&
          authUser!.id.trim().isNotEmpty) {
        doctorIds.add(authUser.id.trim());
      }
    }

    final authEmail = hasDoctorSession
        ? (sess.email ?? '').trim().toLowerCase()
        : (sess?.email ?? authUser?.email ?? doc?.email ?? '')
            .trim()
            .toLowerCase();

    for (final d in allDoctors) {
      final matchById = (d.id.trim().isNotEmpty &&
              doctorIds.contains(d.id.trim())) ||
          (d.userId.trim().isNotEmpty && doctorIds.contains(d.userId.trim()));
      final matchByEmail = authEmail.isNotEmpty &&
          d.email.trim().isNotEmpty &&
          d.email.trim().toLowerCase() == authEmail;
      if (matchById || matchByEmail) {
        if (d.id.trim().isNotEmpty) doctorIds.add(d.id.trim());
        if (d.userId.trim().isNotEmpty) doctorIds.add(d.userId.trim());
      }
    }
    return doctorIds;
  }

  /// Sync Referrals received strictly by the logged-in Doctor (Strict Doctor Isolation)
  Future<void> syncDoctorReferralsFromApi(
      {String? doctorId, String? search, String? status}) async {
    try {
      final authUser = SupabaseService.safeCurrentUser;
      final sess = SessionService().currentSession;
      final sessRoleLower = (sess?.role ?? '').trim().toLowerCase();
      final hasDoctorSession = sess != null &&
          sess.userId.trim().isNotEmpty &&
          (sessRoleLower == 'dentist' || sessRoleLower == 'doctor');
      final authEmail = hasDoctorSession
          ? (sess.email ?? '').trim().toLowerCase()
          : (sess?.email ?? authUser?.email ?? '').trim().toLowerCase();

      // Re-resolve currentDoctor strictly from the authenticated session so stale doctor profiles never persist
      if (hasDoctorSession) {
        final sessIds = <String>{
          sess.userId.trim(),
          if ((sess.metadata['dentistId'] ?? '').toString().trim().isNotEmpty)
            sess.metadata['dentistId'].toString().trim(),
          if ((sess.metadata['userId'] ?? '').toString().trim().isNotEmpty)
            sess.metadata['userId'].toString().trim(),
        };
        final match = allDoctors
            .where((d) =>
                (d.id.trim().isNotEmpty && sessIds.contains(d.id.trim())) ||
                (d.userId.trim().isNotEmpty &&
                    sessIds.contains(d.userId.trim())) ||
                (authEmail.isNotEmpty &&
                    d.email.trim().toLowerCase() == authEmail))
            .firstOrNull;
        if (match != null) {
          currentDoctor = match;
        } else if (currentDoctor != null) {
          final curMatches = (currentDoctor!.id.trim().isNotEmpty &&
                  sessIds.contains(currentDoctor!.id.trim())) ||
              (currentDoctor!.userId.trim().isNotEmpty &&
                  sessIds.contains(currentDoctor!.userId.trim())) ||
              (authEmail.isNotEmpty &&
                  currentDoctor!.email.trim().toLowerCase() == authEmail);
          if (!curMatches) {
            currentDoctor = null;
          }
        }
      } else if (currentDoctor == null &&
          (authEmail.isNotEmpty || (sess?.userId.isNotEmpty == true))) {
        final match = allDoctors
            .where((d) =>
                (authEmail.isNotEmpty &&
                    d.email.trim().toLowerCase() == authEmail) ||
                (d.id.isNotEmpty &&
                    (d.id == authUser?.id ||
                        d.id == sess?.userId ||
                        d.id == sess?.metadata['dentistId']?.toString())) ||
                (d.userId.isNotEmpty &&
                    (d.userId == authUser?.id ||
                        d.userId == sess?.userId ||
                        d.userId == sess?.metadata['userId']?.toString())))
            .firstOrNull;
        if (match != null) {
          currentDoctor = match;
        }
      }

      final doctorIds = _currentDoctorStrictIds(doctorId);
      if (doctorIds.isEmpty) {
        _doctorReceivedReferralsOwnerId = '';
        if (_doctorReceivedPatientReferrals.isNotEmpty) {
          _doctorReceivedPatientReferrals.clear();
          notifyListeners();
        }
        return;
      }

      // Immediately purge stale referrals if the active doctor owner changed
      if (_doctorReceivedReferralsOwnerId.isNotEmpty &&
          !doctorIds.contains(_doctorReceivedReferralsOwnerId)) {
        _doctorReceivedPatientReferrals.clear();
        _doctorReceivedReferralsOwnerId = doctorIds.first;
        notifyListeners();
      }

      final Map<String, PatientReferral> resultMap = {};
      final resp = await ApiService().fetchDoctorPatientReferralsWithStatus(
        doctorId: doctorId,
        search: search,
        status: status,
      );

      if (resp.succeeded) {
        for (final r in resp.referrals) {
          if (r is! Map) continue;
          try {
            final pref = PatientReferral.fromJson(Map<String, dynamic>.from(r));
            final refDocId = pref.doctorId.trim();
            // Strict double-check: receiving specialist doctor ID MUST match authenticated logged-in doctor
            if (refDocId.isEmpty || !doctorIds.contains(refDocId)) continue;
            if (pref.id.isNotEmpty) resultMap[pref.id] = pref;
          } catch (_) {}
        }
        _doctorReceivedReferralsOwnerId = doctorIds.first;
        _doctorReceivedPatientReferrals
          ..clear()
          ..addAll(resultMap.values);
        notifyListeners();
      } else {
        // Offline fallback: purge any cached referral that does not belong to this authenticated doctor
        final beforeLen = _doctorReceivedPatientReferrals.length;
        _doctorReceivedPatientReferrals.removeWhere(
          (r) =>
              r.doctorId.trim().isEmpty ||
              !doctorIds.contains(r.doctorId.trim()),
        );
        if (_doctorReceivedPatientReferrals.length != beforeLen) {
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Error in syncDoctorReferralsFromApi: $e');
    }
  }

  final List<PatientProfile> _doctorOwnedPatients = [];
  String _doctorOwnedPatientsOwnerId = '';

  final List<DoctorModel> _doctorFavouriteDoctors = [];
  final Set<String> _doctorFavouriteDoctorIds = {};
  String _doctorFavouriteDoctorsOwnerId = '';
  bool _isLoadingDoctorFavourites = false;
  String? _doctorFavouritesError;
  String? _lastDoctorFavouriteActionError;

  final Set<String> _doctorFavouriteClinicIds = {};
  String _doctorFavouriteClinicsOwnerId = '';
  bool _isLoadingDoctorFavouriteClinics = false;
  String? _doctorFavouriteClinicsError;
  String? _lastDoctorFavouriteClinicActionError;

  final List<DoctorModel> _clinicFavouriteDoctors = [];
  final Set<String> _clinicFavouriteDoctorIds = {};
  String _clinicFavouriteDoctorsOwnerId = '';
  bool _isLoadingClinicFavouriteDoctors = false;
  String? _clinicFavouriteDoctorsError;
  String? _lastClinicFavouriteDoctorActionError;

  final Set<String> _clinicFavouriteClinicIds = {};
  String _clinicFavouriteClinicsOwnerId = '';
  bool _isLoadingClinicFavouriteClinics = false;
  String? _clinicFavouriteClinicsError;
  String? _lastClinicFavouriteClinicActionError;

  List<PatientProfile> get doctorOwnedPatients =>
      List.unmodifiable(_doctorOwnedPatients);
  bool get isLoadingDoctorFavourites => _isLoadingDoctorFavourites;
  String? get doctorFavouritesError => _doctorFavouritesError;
  String? get lastDoctorFavouriteActionError => _lastDoctorFavouriteActionError;
  bool get isLoadingDoctorFavouriteClinics => _isLoadingDoctorFavouriteClinics;
  String? get doctorFavouriteClinicsError => _doctorFavouriteClinicsError;
  String? get lastDoctorFavouriteClinicActionError =>
      _lastDoctorFavouriteClinicActionError;

  bool get isLoadingClinicFavouriteDoctors => _isLoadingClinicFavouriteDoctors;
  String? get clinicFavouriteDoctorsError => _clinicFavouriteDoctorsError;
  String? get lastClinicFavouriteDoctorActionError =>
      _lastClinicFavouriteDoctorActionError;
  bool get isLoadingClinicFavouriteClinics => _isLoadingClinicFavouriteClinics;
  String? get clinicFavouriteClinicsError => _clinicFavouriteClinicsError;
  String? get lastClinicFavouriteClinicActionError =>
      _lastClinicFavouriteClinicActionError;

  /// True when the active authenticated session belongs to a Clinic account.
  bool get isCurrentSessionClinic {
    final sessRole =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole == 'clinic' ||
        sessRole == 'clinic_admin' ||
        sessRole == 'clinic_manager') {
      return true;
    }
    if (sessRole == 'patient' ||
        sessRole == 'doctor' ||
        sessRole == 'dentist' ||
        sessRole.contains('admin')) {
      return false;
    }
    return _isClinicMode;
  }

  /// True when the active authenticated session belongs to a Doctor / Dentist
  /// (so Find Doctors & Doctor Profile route heart toggles to `/doctor/favourite-doctors`
  /// instead of `/patient/my-doctors`).
  bool get isCurrentSessionDoctor {
    final sessRole =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (sessRole == 'doctor' || sessRole == 'dentist') return true;
    if (sessRole == 'patient' ||
        sessRole == 'clinic' ||
        sessRole == 'clinic_admin' ||
        sessRole == 'clinic_manager' ||
        sessRole.contains('admin')) {
      return false;
    }
    return _isDentistMode || currentDoctor != null;
  }

  /// True if [specialist] is the currently logged-in doctor's own account (blocks self-favouriting).
  bool isDoctorOwnProfile(DoctorModel specialist) {
    final ownIds = _currentDoctorOwnIdentitySet();
    if (ownIds.isEmpty) return false;
    final dId = specialist.id.trim();
    final dUserId = specialist.userId.trim();
    return (dId.isNotEmpty && ownIds.contains(dId)) ||
        (dUserId.isNotEmpty && ownIds.contains(dUserId));
  }

  Set<String> _currentDoctorOwnIdentitySet() {
    final doc = currentDoctor;
    final sess = SessionService().currentSession;
    final authUser = SupabaseService.safeCurrentUser;
    return <String>{
      if (doc != null && doc.id.trim().isNotEmpty) doc.id.trim(),
      if (doc != null && doc.userId.trim().isNotEmpty) doc.userId.trim(),
      if (sess != null && sess.userId.trim().isNotEmpty) sess.userId.trim(),
      if (authUser != null && authUser.id.trim().isNotEmpty) authUser.id.trim(),
    };
  }

  /// Authenticated doctor's own Favourite Specialist Doctors (strictly isolated per doctor account,
  /// excluding deleted, unapproved, or inactive doctors, and never including self)
  List<DoctorModel> get doctorFavouriteDoctors {
    final ownIds = _currentDoctorOwnIdentitySet();
    if (ownIds.isEmpty) return const [];
    if (_doctorFavouriteDoctorsOwnerId.isNotEmpty &&
        !ownIds.contains(_doctorFavouriteDoctorsOwnerId)) {
      return const [];
    }
    return List.unmodifiable(
      _doctorFavouriteDoctors.where(
        (d) =>
            d.isPubliclyEligible &&
            d.isAvailable &&
            !ownIds.contains(d.id.trim()) &&
            (d.userId.trim().isEmpty || !ownIds.contains(d.userId.trim())),
      ),
    );
  }

  bool isDoctorFavouriteSpecialist(DoctorModel specialist) {
    final ownIds = _currentDoctorOwnIdentitySet();
    if (ownIds.isEmpty) return false;
    if (_doctorFavouriteDoctorsOwnerId.isNotEmpty &&
        !ownIds.contains(_doctorFavouriteDoctorsOwnerId)) {
      return false;
    }
    final dId = specialist.id.trim();
    final dUserId = specialist.userId.trim();
    return (dId.isNotEmpty && _doctorFavouriteDoctorIds.contains(dId)) ||
        (dUserId.isNotEmpty && _doctorFavouriteDoctorIds.contains(dUserId));
  }

  DoctorModel parseSpecialistMap(Map<dynamic, dynamic> raw) {
    final m = Map<String, dynamic>.from(raw);
    final parsedPhoto = DoctorModel.parseProfilePhoto(
      m['profileImageUrl'] ??
          m['profilePhoto'] ??
          m['profile_photo'] ??
          m['photoBase64'],
    );
    final modes = DoctorModel.parseConsultationModes(m);
    final publicClinicPhoneFormatted =
        (m['clinicPhoneFormatted'] ?? m['phone'] ?? '').toString().trim();
    final publicClinicPhoneDigits =
        (m['clinicPhone'] ?? m['clinic_phone'] ?? '').toString().trim();
    final parsedLangs = m['languages'] is List
        ? (m['languages'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : const <String>[];
    final verStatus =
        (m['verificationStatus'] ?? m['verification_status'] ?? 'VERIFIED')
            .toString()
            .trim()
            .toUpperCase();

    return DoctorModel(
      id: (m['id'] ?? m['userId'] ?? '').toString().trim(),
      userId: (m['userId'] ?? m['user_id'] ?? '').toString().trim(),
      clinicId: (m['clinicId'] ?? m['clinic_id'] ?? '').toString().trim(),
      name: (m['name'] ?? '').toString().trim(),
      specialty: (m['specialty'] ?? m['speciality'] ?? 'General Medicine')
          .toString()
          .trim(),
      qualification:
          (m['qualification'] ?? m['qualifications'] ?? '').toString().trim(),
      experienceYears: int.tryParse(
              (m['experienceYears'] ?? m['experience_years'] ?? '0')
                  .toString()) ??
          0,
      rating: double.tryParse((m['rating'] ?? '0').toString()) ?? 0.0,
      reviewCount: int.tryParse(
              (m['reviewCount'] ?? m['reviews_count'] ?? '0').toString()) ??
          0,
      clinicName: (m['clinicName'] ?? m['clinic_name'] ?? '').toString().trim(),
      clinicAddress:
          (m['clinicAddress'] ?? m['clinic_address'] ?? m['location'] ?? '')
              .toString()
              .trim(),
      city: (m['city'] ?? '').toString().trim(),
      state: (m['state'] ?? '').toString().trim(),
      pincode: (m['pincode'] ?? '').toString().trim(),
      district: (m['district'] ?? '').toString().trim(),
      associatedClinics:
          DoctorModel.parseAssociatedClinics(m['associatedClinics']),
      // Strictly public clinic contact ONLY — NEVER populate personalPhone on specialist cards!
      phone: publicClinicPhoneFormatted,
      clinicPhone: publicClinicPhoneDigits,
      clinicPhoneCountryCode:
          (m['clinicPhoneCountryCode'] ?? '+91').toString().trim(),
      personalPhone: '',
      canViewPersonalPhone: false,
      email: '',
      status: (m['isAvailable'] == false || m['is_available'] == false)
          ? 'Unavailable'
          : (m['availabilityStatus'] ?? m['availability_status'] ?? m['status'] ?? 'Available').toString().trim(),
      verificationStatus: m['isApproved'] == false
          ? 'PENDING_VERIFICATION'
          : (verStatus.isNotEmpty ? verStatus : 'VERIFIED'),
      nextAvailableSlots: const [],
      consultationFee: (m['consultationFee'] ?? m['consultation_fee'] ?? '')
          .toString()
          .trim(),
      photoBytes: parsedPhoto.bytes,
      profileImageUrl: parsedPhoto.url,
      languages: parsedLangs,
      onlineConsultationEnabled: modes.online,
      inPersonConsultationEnabled: modes.inPerson,
      isDeleted: m['isDeleted'] == true ||
          m['is_deleted'] == true ||
          (m['deleted_at'] ?? m['deletedAt']) != null &&
              (m['deleted_at'] ?? m['deletedAt']).toString().trim().isNotEmpty,
      accountStatus: (m['accountStatus'] ?? m['account_status'] ?? 'ACTIVE')
          .toString()
          .trim(),
    );
  }

  @visibleForTesting
  void setDoctorFavouriteDoctorsForTesting(List<DoctorModel> doctors,
      {String? ownerDoctorId}) {
    final resolvedOwner = (ownerDoctorId ??
            currentDoctor?.userId ??
            currentDoctor?.id ??
            SessionService().currentSession?.userId ??
            '')
        .trim();
    _doctorFavouriteDoctors
      ..clear()
      ..addAll(doctors);
    _doctorFavouriteDoctorIds
      ..clear()
      ..addAll(doctors.map((d) => d.id.trim()).where((id) => id.isNotEmpty));
    _doctorFavouriteDoctorsOwnerId = resolvedOwner;
    notifyListeners();
  }

  /// Sync ONLY the authenticated doctor's own Favourite Specialist Doctors from backend API
  Future<void> syncDoctorFavouriteDoctorsFromApi() async {
    final ownIds = _currentDoctorOwnIdentitySet();
    final sessRole =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    final isDoctorSession = _isDentistMode ||
        sessRole == 'doctor' ||
        sessRole == 'dentist' ||
        currentDoctor != null;
    if (!isDoctorSession || ownIds.isEmpty) return;

    final ownerKey = (currentDoctor?.userId.trim().isNotEmpty == true)
        ? currentDoctor!.userId.trim()
        : ((currentDoctor?.id.trim().isNotEmpty == true)
            ? currentDoctor!.id.trim()
            : (SessionService().currentSession?.userId ?? '').trim());
    if (ownerKey.isEmpty) return;

    _isLoadingDoctorFavourites = true;
    _doctorFavouritesError = null;
    notifyListeners();
    try {
      final res = await ApiService().fetchDoctorFavouriteDoctors();
      if (res['success'] == true) {
        final rawDocs =
            res['doctors'] is List ? res['doctors'] as List : const [];
        final rawIds =
            res['doctorIds'] is List ? res['doctorIds'] as List : const [];
        final parsedDocs = <DoctorModel>[];
        final parsedIds = <String>{};

        for (final id in rawIds) {
          final clean = id.toString().trim();
          if (clean.isNotEmpty && !ownIds.contains(clean)) {
            parsedIds.add(clean);
          }
        }
        for (final item in rawDocs) {
          if (item is! Map) continue;
          final doc = parseSpecialistMap(item);
          if (doc.id.isEmpty || ownIds.contains(doc.id)) continue;
          if (!parsedDocs.any((existing) => existing.id == doc.id)) {
            parsedDocs.add(doc);
          }
          parsedIds.add(doc.id);
        }

        // Resolve any IDs not returned as full objects against _allDoctors
        for (final fid in parsedIds) {
          if (!parsedDocs.any((d) => d.id == fid || d.userId == fid)) {
            final match = _allDoctors
                .where((d) =>
                    (d.id == fid || d.userId == fid) && !ownIds.contains(d.id))
                .firstOrNull;
            if (match != null) parsedDocs.add(match);
          }
        }

        _doctorFavouriteDoctors
          ..clear()
          ..addAll(parsedDocs);
        _doctorFavouriteDoctorIds
          ..clear()
          ..addAll(parsedIds);
        _doctorFavouriteDoctorsOwnerId = ownerKey;
        _doctorFavouritesError = null;
      } else if (res['message'] != null && _doctorFavouriteDoctors.isEmpty) {
        _doctorFavouritesError = res['message'].toString();
      }
    } catch (e) {
      debugPrint('Error syncing doctor favourite doctors: $e');
      if (_doctorFavouriteDoctors.isEmpty) {
        _doctorFavouritesError =
            'Unable to load favourite doctors. Pull down to retry.';
      }
    } finally {
      _isLoadingDoctorFavourites = false;
      notifyListeners();
    }
  }

  /// Toggle a specialist doctor in the authenticated doctor's own Favourite Doctors list
  Future<bool> toggleDoctorFavouriteSpecialist(DoctorModel specialist) async {
    _lastDoctorFavouriteActionError = null;
    final ownIds = _currentDoctorOwnIdentitySet();
    final targetId = specialist.id.trim();
    if (targetId.isEmpty || ownIds.isEmpty) {
      _lastDoctorFavouriteActionError =
          'Please sign in as a doctor to manage favourite doctors.';
      return false;
    }
    if (ownIds.contains(targetId)) {
      _lastDoctorFavouriteActionError =
          'You cannot add yourself to your Favourite Doctors list.';
      return false;
    }

    final ownerKey = (currentDoctor?.userId.trim().isNotEmpty == true)
        ? currentDoctor!.userId.trim()
        : ((currentDoctor?.id.trim().isNotEmpty == true)
            ? currentDoctor!.id.trim()
            : (SessionService().currentSession?.userId ?? '').trim());
    if (ownerKey.isEmpty) {
      _lastDoctorFavouriteActionError =
          'Please sign in again to manage favourite doctors.';
      return false;
    }

    // Reset cache if owner changed
    if (_doctorFavouriteDoctorsOwnerId.isNotEmpty &&
        _doctorFavouriteDoctorsOwnerId != ownerKey) {
      _doctorFavouriteDoctors.clear();
      _doctorFavouriteDoctorIds.clear();
    }
    _doctorFavouriteDoctorsOwnerId = ownerKey;

    final wasFav = isDoctorFavouriteSpecialist(specialist);
    // Block adding pending, rejected, deleted, or inactive doctors as new favourites
    if (!wasFav &&
        (!specialist.isPubliclyEligible || !specialist.isAvailable)) {
      _lastDoctorFavouriteActionError =
          'Only active, verified doctors can be added to favourites.';
      return false;
    }
    final prevDocs = List<DoctorModel>.from(_doctorFavouriteDoctors);
    final prevIds = Set<String>.from(_doctorFavouriteDoctorIds);

    if (wasFav) {
      _doctorFavouriteDoctorIds.remove(targetId);
      if (specialist.userId.trim().isNotEmpty) {
        _doctorFavouriteDoctorIds.remove(specialist.userId.trim());
      }
      _doctorFavouriteDoctors.removeWhere(
        (d) =>
            d.id == targetId ||
            (specialist.userId.trim().isNotEmpty &&
                d.userId == specialist.userId.trim()),
      );
    } else {
      _doctorFavouriteDoctorIds.add(targetId);
      if (!_doctorFavouriteDoctors.any((d) => d.id == targetId)) {
        _doctorFavouriteDoctors.insert(0, specialist);
      }
    }
    notifyListeners();

    final res = wasFav
        ? await ApiService()
            .removeDoctorFavouriteDoctor(targetDoctorId: targetId)
        : await ApiService().addDoctorFavouriteDoctor(targetDoctorId: targetId);

    if (res['success'] == true) {
      if (res['doctors'] is List) {
        final serverDocs = (res['doctors'] as List)
            .whereType<Map>()
            .map(parseSpecialistMap)
            .where((d) => d.id.isNotEmpty && !ownIds.contains(d.id))
            .toList();
        _doctorFavouriteDoctors
          ..clear()
          ..addAll(serverDocs);
      }
      if (res['doctorIds'] is List) {
        _doctorFavouriteDoctorIds
          ..clear()
          ..addAll((res['doctorIds'] as List)
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty));
      }
      _lastDoctorFavouriteActionError = null;
      notifyListeners();
      return true;
    }

    // Surface the truthful backend error reason (e.g. expired session vs eligibility)
    final statusCode = res['statusCode'];
    final rawMsg = (res['message'] ?? '').toString().trim();
    if (statusCode == 401 ||
        statusCode == 403 ||
        rawMsg.toLowerCase().contains('token')) {
      _lastDoctorFavouriteActionError =
          'Session expired. Please log out and log in again.';
    } else if (rawMsg.isNotEmpty) {
      _lastDoctorFavouriteActionError = rawMsg;
    } else {
      _lastDoctorFavouriteActionError =
          'Could not update My Favourite Doctors. Please try again.';
    }

    // Roll back on server error
    _doctorFavouriteDoctors
      ..clear()
      ..addAll(prevDocs);
    _doctorFavouriteDoctorIds
      ..clear()
      ..addAll(prevIds);
    notifyListeners();
    return false;
  }

  /// Authenticated doctor's own Favourite Clinic IDs (strictly isolated per doctor account)
  Set<String> get doctorFavouriteClinicIds {
    final ownIds = _currentDoctorOwnIdentitySet();
    if (ownIds.isEmpty) return const {};
    if (_doctorFavouriteClinicsOwnerId.isNotEmpty &&
        !ownIds.contains(_doctorFavouriteClinicsOwnerId)) {
      return const {};
    }
    return Set.unmodifiable(_doctorFavouriteClinicIds);
  }

  /// Authenticated doctor's own Favourite Clinics resolved against active clinics
  List<ClinicModel> get doctorFavouriteClinics {
    final favIds = doctorFavouriteClinicIds;
    if (favIds.isEmpty) return const [];
    final matched = <ClinicModel>[];
    for (final c in allClinics) {
      final cId = c.id.trim();
      final uId = c.userId.trim();
      if ((cId.isNotEmpty && favIds.contains(cId)) ||
          (uId.isNotEmpty && favIds.contains(uId))) {
        matched.add(c);
      }
    }
    return List.unmodifiable(matched);
  }

  bool isDoctorFavouriteClinic(String clinicId) {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) return false;
    final favIds = doctorFavouriteClinicIds;
    if (favIds.contains(cleanId)) return true;
    final match = _allClinics
        .where((c) => c.id == cleanId || c.userId == cleanId)
        .firstOrNull;
    if (match != null) {
      if (match.id.trim().isNotEmpty && favIds.contains(match.id.trim())) {
        return true;
      }
      if (match.userId.trim().isNotEmpty &&
          favIds.contains(match.userId.trim())) {
        return true;
      }
    }
    return false;
  }

  @visibleForTesting
  void setDoctorFavouriteClinicsForTesting(List<String> clinicIds,
      {String? ownerDoctorId}) {
    final resolvedOwner = (ownerDoctorId ??
            currentDoctor?.userId ??
            currentDoctor?.id ??
            SessionService().currentSession?.userId ??
            '')
        .trim();
    _doctorFavouriteClinicIds
      ..clear()
      ..addAll(clinicIds.map((id) => id.trim()).where((id) => id.isNotEmpty));
    _doctorFavouriteClinicsOwnerId = resolvedOwner;
    _doctorFavouriteClinicsError = null;
    notifyListeners();
  }

  /// Sync ONLY the authenticated doctor's own Favourite Clinics from backend API
  Future<void> syncDoctorFavouriteClinicsFromApi() async {
    final ownIds = _currentDoctorOwnIdentitySet();
    final sessRole =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    final isDoctorSession = _isDentistMode ||
        sessRole == 'doctor' ||
        sessRole == 'dentist' ||
        currentDoctor != null;
    if (!isDoctorSession || ownIds.isEmpty) return;

    final ownerKey = (currentDoctor?.userId.trim().isNotEmpty == true)
        ? currentDoctor!.userId.trim()
        : ((currentDoctor?.id.trim().isNotEmpty == true)
            ? currentDoctor!.id.trim()
            : (SessionService().currentSession?.userId ?? '').trim());
    if (ownerKey.isEmpty) return;

    if (_doctorFavouriteClinicsOwnerId.isNotEmpty &&
        _doctorFavouriteClinicsOwnerId != ownerKey) {
      _doctorFavouriteClinicIds.clear();
    }

    _isLoadingDoctorFavouriteClinics = true;
    _doctorFavouriteClinicsError = null;
    notifyListeners();
    try {
      final res = await ApiService().fetchDoctorFavouriteClinics();
      if (res['success'] == true) {
        final rawIds =
            res['clinicIds'] is List ? res['clinicIds'] as List : const [];
        _doctorFavouriteClinicIds
          ..clear()
          ..addAll(rawIds
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty));
        _doctorFavouriteClinicsOwnerId = ownerKey;
        _doctorFavouriteClinicsError = null;
      } else if (res['message'] != null && _doctorFavouriteClinicIds.isEmpty) {
        _doctorFavouriteClinicsError = res['message'].toString();
      }
    } catch (e) {
      debugPrint('Error syncing doctor favourite clinics: $e');
      if (_doctorFavouriteClinicIds.isEmpty) {
        _doctorFavouriteClinicsError =
            'Unable to load favourite clinics. Pull down to retry.';
      }
    } finally {
      _isLoadingDoctorFavouriteClinics = false;
      notifyListeners();
    }
  }

  /// Toggle a clinic in the authenticated doctor's own Favourite Clinics list
  Future<bool> toggleDoctorFavouriteClinic(ClinicModel clinic) async {
    _lastDoctorFavouriteClinicActionError = null;
    final ownIds = _currentDoctorOwnIdentitySet();
    final targetId =
        clinic.id.trim().isNotEmpty ? clinic.id.trim() : clinic.userId.trim();
    if (targetId.isEmpty || ownIds.isEmpty) {
      _lastDoctorFavouriteClinicActionError =
          'Please sign in as a doctor to manage favourite clinics.';
      return false;
    }

    final ownerKey = (currentDoctor?.userId.trim().isNotEmpty == true)
        ? currentDoctor!.userId.trim()
        : ((currentDoctor?.id.trim().isNotEmpty == true)
            ? currentDoctor!.id.trim()
            : (SessionService().currentSession?.userId ?? '').trim());
    if (ownerKey.isEmpty) {
      _lastDoctorFavouriteClinicActionError =
          'Please sign in again to manage favourite clinics.';
      return false;
    }

    if (_doctorFavouriteClinicsOwnerId.isNotEmpty &&
        _doctorFavouriteClinicsOwnerId != ownerKey) {
      _doctorFavouriteClinicIds.clear();
    }
    _doctorFavouriteClinicsOwnerId = ownerKey;

    final wasFav = isDoctorFavouriteClinic(targetId);
    final prevIds = Set<String>.from(_doctorFavouriteClinicIds);

    if (wasFav) {
      _doctorFavouriteClinicIds.remove(targetId);
      if (clinic.userId.trim().isNotEmpty) {
        _doctorFavouriteClinicIds.remove(clinic.userId.trim());
      }
    } else {
      _doctorFavouriteClinicIds.add(targetId);
    }
    notifyListeners();

    final res = wasFav
        ? await ApiService().removeDoctorFavouriteClinic(clinicId: targetId)
        : await ApiService().addDoctorFavouriteClinic(clinicId: targetId);

    if (res['success'] == true) {
      if (res['clinicIds'] is List) {
        _doctorFavouriteClinicIds
          ..clear()
          ..addAll((res['clinicIds'] as List)
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty));
      }
      _lastDoctorFavouriteClinicActionError = null;
      notifyListeners();
      return true;
    }

    final statusCode = res['statusCode'];
    final rawMsg = (res['message'] ?? '').toString().trim();
    if (statusCode == 401 ||
        statusCode == 403 ||
        rawMsg.toLowerCase().contains('token')) {
      _lastDoctorFavouriteClinicActionError =
          'Session expired. Please log out and log in again.';
    } else if (rawMsg.isNotEmpty) {
      _lastDoctorFavouriteClinicActionError = rawMsg;
    } else {
      _lastDoctorFavouriteClinicActionError =
          'Could not update My Favourite Clinics. Please try again.';
    }

    _doctorFavouriteClinicIds
      ..clear()
      ..addAll(prevIds);
    notifyListeners();
    return false;
  }

  // ───────────────────────────────────────────────────────────────────────────
  // CLINIC FAVOURITE DOCTORS & FAVOURITE CLINICS (STRICTLY CLINIC-SCOPED)
  // ───────────────────────────────────────────────────────────────────────────

  Set<String> _currentClinicOwnIdentitySet() {
    final ids = <String>{};
    final sess = SessionService().currentSession;
    final sessRole = (sess?.role ?? '').trim().toLowerCase();
    final isClinicRole = sessRole == 'clinic' ||
        sessRole == 'clinic_admin' ||
        sessRole == 'clinic_manager';
    if (isClinicRole && sess != null) {
      if (sess.userId.trim().isNotEmpty) ids.add(sess.userId.trim());
      final metaClinicId =
          (sess.metadata['clinicId'] ?? sess.metadata['clinic_id'] ?? '')
              .toString()
              .trim();
      if (metaClinicId.isNotEmpty) ids.add(metaClinicId);
    }
    final resolved = resolveClinic();
    if (resolved != null && (isClinicRole || _isClinicMode)) {
      if (resolved.id.trim().isNotEmpty) ids.add(resolved.id.trim());
      if (resolved.userId.trim().isNotEmpty) ids.add(resolved.userId.trim());
    }
    return ids;
  }

  String _currentClinicFavouriteOwnerKey() {
    final sess = SessionService().currentSession;
    final sessRole = (sess?.role ?? '').trim().toLowerCase();
    if ((sessRole == 'clinic' ||
            sessRole == 'clinic_admin' ||
            sessRole == 'clinic_manager') &&
        sess != null &&
        sess.userId.trim().isNotEmpty) {
      return sess.userId.trim();
    }
    final resolved = resolveClinic();
    if (resolved != null && _isClinicMode) {
      if (resolved.userId.trim().isNotEmpty) return resolved.userId.trim();
      if (resolved.id.trim().isNotEmpty) return resolved.id.trim();
    }
    return '';
  }

  /// True if [clinic] is the currently logged-in clinic's own record (blocks self-favouriting).
  bool isOwnClinicRecord(ClinicModel clinic) {
    final ownIds = _currentClinicOwnIdentitySet();
    if (ownIds.isEmpty) return false;
    final cId = clinic.id.trim();
    final uId = clinic.userId.trim();
    return (cId.isNotEmpty && ownIds.contains(cId)) ||
        (uId.isNotEmpty && ownIds.contains(uId));
  }

  /// Authenticated clinic's own Favourite Doctors (strictly isolated per clinic account)
  List<DoctorModel> get clinicFavouriteDoctors {
    final ownIds = _currentClinicOwnIdentitySet();
    if (ownIds.isEmpty) return const [];
    if (_clinicFavouriteDoctorsOwnerId.isNotEmpty &&
        !ownIds.contains(_clinicFavouriteDoctorsOwnerId)) {
      return const [];
    }
    if (_clinicFavouriteDoctors.isNotEmpty) {
      return List.unmodifiable(_clinicFavouriteDoctors);
    }
    if (_clinicFavouriteDoctorIds.isEmpty) return const [];
    final matched = <DoctorModel>[];
    for (final d in allDoctors) {
      final dId = d.id.trim();
      final uId = d.userId.trim();
      if ((dId.isNotEmpty && _clinicFavouriteDoctorIds.contains(dId)) ||
          (uId.isNotEmpty && _clinicFavouriteDoctorIds.contains(uId))) {
        matched.add(d);
      }
    }
    return List.unmodifiable(matched);
  }

  Set<String> get clinicFavouriteDoctorIds {
    final ownIds = _currentClinicOwnIdentitySet();
    if (ownIds.isEmpty) return const {};
    if (_clinicFavouriteDoctorsOwnerId.isNotEmpty &&
        !ownIds.contains(_clinicFavouriteDoctorsOwnerId)) {
      return const {};
    }
    return Set.unmodifiable(_clinicFavouriteDoctorIds);
  }

  bool isClinicFavouriteDoctor(DoctorModel doctor) {
    final favIds = clinicFavouriteDoctorIds;
    if (favIds.isEmpty) return false;
    final dId = doctor.id.trim();
    final uId = doctor.userId.trim();
    return (dId.isNotEmpty && favIds.contains(dId)) ||
        (uId.isNotEmpty && favIds.contains(uId));
  }

  @visibleForTesting
  void setClinicFavouriteDoctorsForTesting(List<DoctorModel> doctors,
      {String? ownerClinicId}) {
    final resolvedOwner =
        (ownerClinicId ?? _currentClinicFavouriteOwnerKey()).trim();
    _clinicFavouriteDoctors
      ..clear()
      ..addAll(doctors);
    _clinicFavouriteDoctorIds
      ..clear()
      ..addAll(doctors.map((d) => d.id.trim()).where((id) => id.isNotEmpty));
    _clinicFavouriteDoctorsOwnerId = resolvedOwner;
    _clinicFavouriteDoctorsError = null;
    notifyListeners();
  }

  /// Sync ONLY the authenticated clinic's own Favourite Doctors from backend API
  Future<void> syncClinicFavouriteDoctorsFromApi() async {
    final ownIds = _currentClinicOwnIdentitySet();
    final ownerKey = _currentClinicFavouriteOwnerKey();
    if (!isCurrentSessionClinic || ownIds.isEmpty || ownerKey.isEmpty) return;

    if (_clinicFavouriteDoctorsOwnerId.isNotEmpty &&
        _clinicFavouriteDoctorsOwnerId != ownerKey) {
      _clinicFavouriteDoctors.clear();
      _clinicFavouriteDoctorIds.clear();
    }

    _isLoadingClinicFavouriteDoctors = true;
    _clinicFavouriteDoctorsError = null;
    notifyListeners();
    try {
      final res = await ApiService().fetchClinicFavouriteDoctors();
      if (res['success'] == true) {
        final rawDocs =
            res['doctors'] is List ? res['doctors'] as List : const [];
        final parsed = rawDocs
            .whereType<Map>()
            .map(parseSpecialistMap)
            .where((d) => d.id.isNotEmpty)
            .toList();
        final rawIds =
            res['doctorIds'] is List ? res['doctorIds'] as List : const [];
        final mergedIds = <String>{
          ...parsed.map((d) => d.id.trim()).where((id) => id.isNotEmpty),
          ...rawIds
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty),
        };
        _clinicFavouriteDoctors
          ..clear()
          ..addAll(parsed);
        _clinicFavouriteDoctorIds
          ..clear()
          ..addAll(mergedIds);
        _clinicFavouriteDoctorsOwnerId = ownerKey;
        _clinicFavouriteDoctorsError = null;
      } else if (res['message'] != null &&
          _clinicFavouriteDoctors.isEmpty &&
          _clinicFavouriteDoctorIds.isEmpty) {
        _clinicFavouriteDoctorsError = res['message'].toString();
      }
    } catch (e) {
      debugPrint('Error syncing clinic favourite doctors: $e');
      if (_clinicFavouriteDoctors.isEmpty &&
          _clinicFavouriteDoctorIds.isEmpty) {
        _clinicFavouriteDoctorsError =
            'Unable to load favourite doctors. Pull down to retry.';
      }
    } finally {
      _isLoadingClinicFavouriteDoctors = false;
      notifyListeners();
    }
  }

  /// Toggle a doctor in the authenticated clinic's own Favourite Doctors list (immediate optimistic heart + rollback on error)
  Future<bool> toggleClinicFavouriteDoctor(DoctorModel doctor) async {
    _lastClinicFavouriteDoctorActionError = null;
    final ownerKey = _currentClinicFavouriteOwnerKey();
    final targetId =
        doctor.id.trim().isNotEmpty ? doctor.id.trim() : doctor.userId.trim();
    if (targetId.isEmpty || ownerKey.isEmpty) {
      _lastClinicFavouriteDoctorActionError =
          'Please sign in as a clinic to manage favourite doctors.';
      return false;
    }

    if (_clinicFavouriteDoctorsOwnerId.isNotEmpty &&
        _clinicFavouriteDoctorsOwnerId != ownerKey) {
      _clinicFavouriteDoctors.clear();
      _clinicFavouriteDoctorIds.clear();
    }
    _clinicFavouriteDoctorsOwnerId = ownerKey;

    final wasFav = isClinicFavouriteDoctor(doctor);
    final prevDocs = List<DoctorModel>.from(_clinicFavouriteDoctors);
    final prevIds = Set<String>.from(_clinicFavouriteDoctorIds);

    if (wasFav) {
      _clinicFavouriteDoctors.removeWhere((d) =>
          d.id == targetId ||
          (doctor.userId.isNotEmpty && d.userId == doctor.userId));
      _clinicFavouriteDoctorIds.remove(targetId);
      if (doctor.userId.trim().isNotEmpty) {
        _clinicFavouriteDoctorIds.remove(doctor.userId.trim());
      }
    } else {
      if (!_clinicFavouriteDoctors.any((d) => d.id == targetId)) {
        _clinicFavouriteDoctors.insert(0, doctor);
      }
      _clinicFavouriteDoctorIds.add(targetId);
    }
    notifyListeners();

    final res = wasFav
        ? await ApiService()
            .removeClinicFavouriteDoctor(targetDoctorId: targetId)
        : await ApiService().addClinicFavouriteDoctor(targetDoctorId: targetId);

    if (res['success'] == true) {
      if (res['doctors'] is List) {
        final parsed = (res['doctors'] as List)
            .whereType<Map>()
            .map(parseSpecialistMap)
            .where((d) => d.id.isNotEmpty)
            .toList();
        _clinicFavouriteDoctors
          ..clear()
          ..addAll(parsed);
      }
      if (res['doctorIds'] is List) {
        _clinicFavouriteDoctorIds
          ..clear()
          ..addAll((res['doctorIds'] as List)
              .map((e) => e.toString().trim())
              .where((id) => id.isNotEmpty));
      }
      _lastClinicFavouriteDoctorActionError = null;
      notifyListeners();
      return true;
    }

    final statusCode = res['statusCode'];
    final rawMsg = (res['message'] ?? '').toString().trim();
    if (statusCode == 401 ||
        statusCode == 403 ||
        rawMsg.toLowerCase().contains('token')) {
      _lastClinicFavouriteDoctorActionError =
          'Session expired. Please log out and log in again.';
    } else if (rawMsg.isNotEmpty) {
      _lastClinicFavouriteDoctorActionError = rawMsg;
    } else {
      _lastClinicFavouriteDoctorActionError =
          'Could not update Favourite Doctors. Please try again.';
    }

    _clinicFavouriteDoctors
      ..clear()
      ..addAll(prevDocs);
    _clinicFavouriteDoctorIds
      ..clear()
      ..addAll(prevIds);
    notifyListeners();
    return false;
  }

  /// Authenticated clinic's own Favourite Clinic IDs (strictly isolated per clinic account)
  Set<String> get clinicFavouriteClinicIds {
    final ownIds = _currentClinicOwnIdentitySet();
    if (ownIds.isEmpty) return const {};
    if (_clinicFavouriteClinicsOwnerId.isNotEmpty &&
        !ownIds.contains(_clinicFavouriteClinicsOwnerId)) {
      return const {};
    }
    return Set.unmodifiable(_clinicFavouriteClinicIds);
  }

  /// Authenticated clinic's own Favourite Clinics resolved against active clinics (excludes own clinic)
  List<ClinicModel> get clinicFavouriteClinics {
    final favIds = clinicFavouriteClinicIds;
    if (favIds.isEmpty) return const [];
    final matched = <ClinicModel>[];
    for (final c in allClinics) {
      if (isOwnClinicRecord(c)) continue;
      final cId = c.id.trim();
      final uId = c.userId.trim();
      if ((cId.isNotEmpty && favIds.contains(cId)) ||
          (uId.isNotEmpty && favIds.contains(uId))) {
        matched.add(c);
      }
    }
    return List.unmodifiable(matched);
  }

  bool isClinicFavouriteClinic(String clinicId) {
    final cleanId = clinicId.trim();
    if (cleanId.isEmpty) return false;
    final favIds = clinicFavouriteClinicIds;
    if (favIds.contains(cleanId)) return true;
    final match = _allClinics
        .where((c) => c.id == cleanId || c.userId == cleanId)
        .firstOrNull;
    if (match != null) {
      if (match.id.trim().isNotEmpty && favIds.contains(match.id.trim())) {
        return true;
      }
      if (match.userId.trim().isNotEmpty &&
          favIds.contains(match.userId.trim())) {
        return true;
      }
    }
    return false;
  }

  @visibleForTesting
  void setClinicFavouriteClinicsForTesting(List<String> clinicIds,
      {String? ownerClinicId}) {
    final resolvedOwner =
        (ownerClinicId ?? _currentClinicFavouriteOwnerKey()).trim();
    _clinicFavouriteClinicIds
      ..clear()
      ..addAll(clinicIds.map((id) => id.trim()).where((id) => id.isNotEmpty));
    _clinicFavouriteClinicsOwnerId = resolvedOwner;
    _clinicFavouriteClinicsError = null;
    notifyListeners();
  }

  /// Sync ONLY the authenticated clinic's own Favourite Clinics from backend API
  Future<void> syncClinicFavouriteClinicsFromApi() async {
    final ownIds = _currentClinicOwnIdentitySet();
    final ownerKey = _currentClinicFavouriteOwnerKey();
    if (!isCurrentSessionClinic || ownIds.isEmpty || ownerKey.isEmpty) return;

    if (_clinicFavouriteClinicsOwnerId.isNotEmpty &&
        _clinicFavouriteClinicsOwnerId != ownerKey) {
      _clinicFavouriteClinicIds.clear();
    }

    _isLoadingClinicFavouriteClinics = true;
    _clinicFavouriteClinicsError = null;
    notifyListeners();
    try {
      final res = await ApiService().fetchClinicFavouriteClinics();
      if (res['success'] == true) {
        final rawIds =
            res['clinicIds'] is List ? res['clinicIds'] as List : const [];
        _clinicFavouriteClinicIds
          ..clear()
          ..addAll(
            rawIds
                .map((e) => e.toString().trim())
                .where((id) => id.isNotEmpty && !ownIds.contains(id)),
          );
        _clinicFavouriteClinicsOwnerId = ownerKey;
        _clinicFavouriteClinicsError = null;
      } else if (res['message'] != null && _clinicFavouriteClinicIds.isEmpty) {
        _clinicFavouriteClinicsError = res['message'].toString();
      }
    } catch (e) {
      debugPrint('Error syncing clinic favourite clinics: $e');
      if (_clinicFavouriteClinicIds.isEmpty) {
        _clinicFavouriteClinicsError =
            'Unable to load favourite clinics. Pull down to retry.';
      }
    } finally {
      _isLoadingClinicFavouriteClinics = false;
      notifyListeners();
    }
  }

  /// Toggle another clinic in the authenticated clinic's own Favourite Clinics list
  Future<bool> toggleClinicFavouriteClinic(ClinicModel clinic) async {
    _lastClinicFavouriteClinicActionError = null;
    final ownerKey = _currentClinicFavouriteOwnerKey();
    final targetId =
        clinic.id.trim().isNotEmpty ? clinic.id.trim() : clinic.userId.trim();
    if (targetId.isEmpty || ownerKey.isEmpty) {
      _lastClinicFavouriteClinicActionError =
          'Please sign in as a clinic to manage favourite clinics.';
      return false;
    }
    if (isOwnClinicRecord(clinic)) {
      _lastClinicFavouriteClinicActionError =
          'You cannot add your own clinic to Favourite Clinics.';
      return false;
    }

    if (_clinicFavouriteClinicsOwnerId.isNotEmpty &&
        _clinicFavouriteClinicsOwnerId != ownerKey) {
      _clinicFavouriteClinicIds.clear();
    }
    _clinicFavouriteClinicsOwnerId = ownerKey;

    final wasFav = isClinicFavouriteClinic(targetId);
    final prevIds = Set<String>.from(_clinicFavouriteClinicIds);

    if (wasFav) {
      _clinicFavouriteClinicIds.remove(targetId);
      if (clinic.userId.trim().isNotEmpty) {
        _clinicFavouriteClinicIds.remove(clinic.userId.trim());
      }
    } else {
      _clinicFavouriteClinicIds.add(targetId);
    }
    notifyListeners();

    final res = wasFav
        ? await ApiService().removeClinicFavouriteClinic(clinicId: targetId)
        : await ApiService().addClinicFavouriteClinic(clinicId: targetId);

    if (res['success'] == true) {
      if (res['clinicIds'] is List) {
        final ownIds = _currentClinicOwnIdentitySet();
        _clinicFavouriteClinicIds
          ..clear()
          ..addAll(
            (res['clinicIds'] as List)
                .map((e) => e.toString().trim())
                .where((id) => id.isNotEmpty && !ownIds.contains(id)),
          );
      }
      _lastClinicFavouriteClinicActionError = null;
      notifyListeners();
      return true;
    }

    final statusCode = res['statusCode'];
    final rawMsg = (res['message'] ?? '').toString().trim();
    if (statusCode == 401 ||
        statusCode == 403 ||
        rawMsg.toLowerCase().contains('token')) {
      _lastClinicFavouriteClinicActionError =
          'Session expired. Please log out and log in again.';
    } else if (rawMsg.isNotEmpty) {
      _lastClinicFavouriteClinicActionError = rawMsg;
    } else {
      _lastClinicFavouriteClinicActionError =
          'Could not update Favourite Clinics. Please try again.';
    }

    _clinicFavouriteClinicIds
      ..clear()
      ..addAll(prevIds);
    notifyListeners();
    return false;
  }

  @visibleForTesting
  void setPatientsForTesting(List<PatientProfile> patients) {
    _allPatients
      ..clear()
      ..addAll(patients);
    notifyListeners();
  }

  @visibleForTesting
  void setDoctorOwnedPatientsForTesting(List<PatientProfile> patients,
      {String? ownerDoctorId}) {
    final resolvedOwner = (ownerDoctorId ??
            currentDoctor?.id ??
            currentDoctor?.userId ??
            SessionService().currentSession?.userId ??
            '')
        .trim();
    _doctorOwnedPatients
      ..clear()
      ..addAll(patients);
    _doctorOwnedPatientsOwnerId = resolvedOwner;
    notifyListeners();
  }

  /// Propagates a patient's latest preferred languages across all doctor-facing caches
  /// (`_doctorOwnedPatients`, `_allPatients`, `_requests`, `_dentistAssignedRequests`)
  /// so language updates appear live without requiring logout/login.
  void upsertPatientLanguagesInCache({
    String? patientId,
    String? phone,
    required List<String> languages,
    bool notify = true,
  }) {
    final cleanPid = (patientId ?? '').trim();
    final cleanDigits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    final phone10 = cleanDigits.length >= 10
        ? cleanDigits.substring(cleanDigits.length - 10)
        : cleanDigits;
    if (cleanPid.isEmpty && phone10.length < 10) return;

    final normalizedLangs = PatientProfile.parseLanguages(languages);

    bool matchesPatient(String idVal, String phoneVal) {
      if (cleanPid.isNotEmpty && idVal.trim() == cleanPid) return true;
      if (phone10.length >= 10) {
        final pd = phoneVal.replaceAll(RegExp(r'\D'), '');
        final p10 = pd.length >= 10 ? pd.substring(pd.length - 10) : pd;
        if (p10 == phone10) return true;
      }
      return false;
    }

    for (final p in _doctorOwnedPatients) {
      if (matchesPatient(p.id, p.phone)) {
        p.languages = List<String>.from(normalizedLangs);
      }
    }
    for (final p in _allPatients) {
      if (matchesPatient(p.id, p.phone)) {
        p.languages = List<String>.from(normalizedLangs);
      }
    }
    for (final r in _requests) {
      if (matchesPatient(r.patientId ?? '', r.patientPhone)) {
        r.patientLanguages = List<String>.from(normalizedLangs);
      }
    }
    for (final r in _dentistAssignedRequests) {
      if (matchesPatient(r.patientId ?? '', r.patientPhone)) {
        r.patientLanguages = List<String>.from(normalizedLangs);
      }
    }
    if (notify) {
      notifyListeners();
    }
  }

  /// Sync ONLY patients legitimately associated with the currently logged-in doctor from backend API.
  Future<void> syncDoctorOwnedPatientsFromApi({String? search}) async {
    final doc = currentDoctor;
    final sess = SessionService().currentSession;
    final sessRole = (sess?.role ?? '').trim().toLowerCase();
    final isDoctorSession = _isDentistMode ||
        sessRole == 'doctor' ||
        sessRole == 'dentist' ||
        doc != null;
    if (!isDoctorSession) return;

    final ownerKey = (doc?.id.isNotEmpty == true)
        ? doc!.id.trim()
        : ((doc?.userId.isNotEmpty == true)
            ? doc!.userId.trim()
            : (sess?.userId ?? '').trim());
    if (ownerKey.isEmpty) return;

    try {
      final rows = await ApiService().fetchDoctorPatients(search: search);
      final parsed = <PatientProfile>[];
      final seenKeys = <String>{};

      for (final item in rows) {
        if (item is! Map) continue;
        final id = (item['id'] ?? '').toString().trim();
        final name = (item['name'] ?? '').toString().trim();
        final phone = (item['phone'] ?? '').toString().trim();
        final cleanDigits = phone.replaceAll(RegExp(r'\D'), '');
        final raw10 = cleanDigits.length >= 10
            ? cleanDigits.substring(cleanDigits.length - 10)
            : cleanDigits;
        if (name.isEmpty && raw10.isEmpty) continue;
        final key = raw10.isNotEmpty
            ? 'p:$raw10'
            : (id.isNotEmpty ? 'id:$id' : 'n:${name.toLowerCase()}');
        if (!seenKeys.add(key)) continue;

        final parsedLangs = PatientProfile.parseLanguages(
          item['languages'],
          preferredFallback:
              item['preferredLanguage'] ?? item['preferred_language'],
        );

        final patientProfile = PatientProfile(
          id: id,
          name: name,
          phone: raw10.isNotEmpty ? raw10 : phone,
          email: (item['email'] ?? '').toString().trim(),
          age: (item['age'] ?? '').toString().trim(),
          gender: (item['gender'] ?? '').toString().trim(),
          bloodGroup: (item['bloodGroup'] ?? item['blood_group'] ?? '')
              .toString()
              .trim(),
          city: (item['city'] ?? '').toString().trim(),
          state: (item['state'] ?? '').toString().trim(),
          district: (item['district'] ?? '').toString().trim(),
          districtId: (item['districtId'] ?? item['district_id'])?.toString(),
          pincode: (item['pincode'] ?? '').toString().trim(),
          address: (item['address'] ?? '').toString().trim(),
          emergencyContact:
              (item['emergencyContact'] ?? item['emergency_contact'] ?? '')
                  .toString()
                  .trim(),
          languages: parsedLangs,
        );
        parsed.add(patientProfile);

        // Keep _allPatients & appointment requests synced with the latest patient language preference
        upsertPatientLanguagesInCache(
          patientId: id,
          phone: raw10.isNotEmpty ? raw10 : phone,
          languages: parsedLangs,
          notify: false,
        );
      }

      if (search == null || search.trim().isEmpty) {
        _doctorOwnedPatients
          ..clear()
          ..addAll(parsed);
        _doctorOwnedPatientsOwnerId = ownerKey;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error in syncDoctorOwnedPatientsFromApi: $e');
    }
  }

  /// Get patients associated strictly with the currently logged-in doctor (never other doctors' patients)
  List<PatientProfile> getDentistAssociatedPatients() {
    var doc = currentDoctor;
    final authUser = SupabaseService.safeCurrentUser;
    final sess = SessionService().currentSession;
    final authEmail =
        (authUser?.email ?? sess?.email ?? '').trim().toLowerCase();
    final authName = (authUser?.userMetadata?['name'] ?? sess?.name ?? '')
        .toString()
        .toLowerCase();
    final sessUserId = (sess?.userId ?? '').trim();

    if (doc == null && (authEmail.isNotEmpty || sessUserId.isNotEmpty)) {
      final match = allDoctors
          .where((d) =>
              (authEmail.isNotEmpty && d.email.toLowerCase() == authEmail) ||
              (d.id.isNotEmpty &&
                  (d.id == authUser?.id || d.id == sessUserId)) ||
              (d.userId.isNotEmpty &&
                  (d.userId == authUser?.id || d.userId == sessUserId)) ||
              (authName.isNotEmpty && d.name.toLowerCase().contains(authName)))
          .firstOrNull;
      if (match != null) {
        doc = match;
      }
    }

    final docNameClean = (doc?.name ?? '')
        .replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();
    final docId = (doc?.id ?? '').trim();
    final docUserId = (doc?.userId ?? '').trim();
    final docEmail = (doc?.email ?? '').trim().toLowerCase();
    final authUserId = (authUser?.id ?? '').trim();

    final myDoctorIds = <String>{
      if (docId.isNotEmpty) docId,
      if (docUserId.isNotEmpty) docUserId,
      if (sessUserId.isNotEmpty) sessUserId,
      if (authUserId.isNotEmpty) authUserId,
      if (docEmail.isNotEmpty) docEmail,
      if (authEmail.isNotEmpty) authEmail,
    };

    for (final d in allDoctors) {
      if (myDoctorIds.contains(d.id) ||
          (d.userId.isNotEmpty && myDoctorIds.contains(d.userId)) ||
          (d.email.isNotEmpty && myDoctorIds.contains(d.email.toLowerCase()))) {
        if (d.id.isNotEmpty) myDoctorIds.add(d.id);
        if (d.userId.isNotEmpty) myDoctorIds.add(d.userId);
        if (d.email.isNotEmpty) myDoctorIds.add(d.email.toLowerCase());
      }
    }

    if (myDoctorIds.isEmpty && docNameClean.isEmpty) {
      return [];
    }

    bool isAssignedToMe(PatientConsultationRequest r) {
      final aId = r.assignedDoctorId?.trim();
      if (aId != null && aId.isNotEmpty) {
        return myDoctorIds.contains(aId);
      }
      final aName = r.assignedDoctorName
          ?.replaceAll(RegExp(r'^dr\.?\s*', caseSensitive: false), '')
          .trim()
          .toLowerCase();
      if (docNameClean.isNotEmpty &&
          aName != null &&
          aName.isNotEmpty &&
          aName == docNameClean) {
        return true;
      }
      return false;
    }

    final Map<String, PatientProfile> associatedMap = {};

    String patientDedupeKey(
        {required String id, required String phone, required String name}) {
      final cleanPhone = phone.replaceAll(RegExp(r'[^0-9]'), '');
      final raw10 = cleanPhone.length >= 10
          ? cleanPhone.substring(cleanPhone.length - 10)
          : cleanPhone;
      if (raw10.isNotEmpty) return 'phone:$raw10';
      if (id.trim().isNotEmpty) return 'id:${id.trim()}';
      return 'name:${name.trim().toLowerCase()}';
    }

    final Set<String> knownDeletedPatientIds = {};
    final Set<String> knownDeletedPatientPhones = {};
    for (final p in [..._doctorOwnedPatients, ..._allPatients]) {
      if (p.isAccountDeleted) {
        if (p.id.trim().isNotEmpty) knownDeletedPatientIds.add(p.id.trim());
        final pDigits = p.phone.replaceAll(RegExp(r'[^0-9]'), '');
        final p10 = pDigits.length >= 10
            ? pDigits.substring(pDigits.length - 10)
            : pDigits;
        if (p10.isNotEmpty) knownDeletedPatientPhones.add(p10);
      }
    }

    // 0. Authoritative backend-scoped doctor patients (strictly bound to current doctor ID, excluding deleted accounts)
    if (_doctorOwnedPatients.isNotEmpty &&
        (_doctorOwnedPatientsOwnerId.isEmpty ||
            myDoctorIds.contains(_doctorOwnedPatientsOwnerId))) {
      for (final p in _doctorOwnedPatients) {
        if (p.isAccountDeleted) continue;
        if (p.name.trim().isEmpty && p.phone.trim().isEmpty) continue;
        final key = patientDedupeKey(id: p.id, phone: p.phone, name: p.name);
        associatedMap[key] = p;
      }
    }

    // 1. From dentist assigned requests & timeline requests (strictly assigned to this doctor)
    final allPool = [
      ..._dentistAssignedRequests.where((r) => isAssignedToMe(r)),
      ..._requests.where((r) => isAssignedToMe(r)),
    ];

    for (final req in allPool) {
      if (req.patientName.trim().isEmpty) continue;
      final reqPid = (req.patientId ?? '').trim();
      final cleanPhone = req.patientPhone.replaceAll(RegExp(r'[^0-9]'), '');
      final raw10 = cleanPhone.length >= 10
          ? cleanPhone.substring(cleanPhone.length - 10)
          : cleanPhone;
      if ((reqPid.isNotEmpty && knownDeletedPatientIds.contains(reqPid)) ||
          (raw10.isNotEmpty && knownDeletedPatientPhones.contains(raw10))) {
        continue;
      }
      final key =
          patientDedupeKey(id: reqPid, phone: raw10, name: req.patientName);

      if (!associatedMap.containsKey(key)) {
        associatedMap[key] = PatientProfile(
          id: (req.patientId?.isNotEmpty == true) ? req.patientId! : req.id,
          name: req.patientName.trim(),
          phone: raw10.isNotEmpty ? raw10 : req.patientPhone,
          email: '',
          age: '',
          gender: '',
          city: req.city,
          pincode: req.pincode,
          address: req.preferredLocation.isNotEmpty
              ? req.preferredLocation
              : req.state,
          emergencyContact: req.problemDescription,
        );
      }
    }

    // 2. From doctor received referrals (strictly belonging to this doctor, excluding deleted patients)
    for (final ref in _doctorReceivedPatientReferrals) {
      if (ref.referredPatientAccountDeleted) continue;
      if (ref.doctorId.trim().isNotEmpty &&
          !myDoctorIds.contains(ref.doctorId.trim())) {
        continue;
      }
      if (ref.referredPatientName.trim().isEmpty) continue;
      final refPid = (ref.referredPatientId ?? '').trim();
      final cleanPhone =
          ref.referredPatientMobile.replaceAll(RegExp(r'[^0-9]'), '');
      final raw10 = cleanPhone.length >= 10
          ? cleanPhone.substring(cleanPhone.length - 10)
          : cleanPhone;
      if ((refPid.isNotEmpty && knownDeletedPatientIds.contains(refPid)) ||
          (raw10.isNotEmpty && knownDeletedPatientPhones.contains(raw10))) {
        continue;
      }
      final key = patientDedupeKey(
        id: refPid,
        phone: raw10,
        name: ref.referredPatientName,
      );

      if (!associatedMap.containsKey(key)) {
        associatedMap[key] = PatientProfile(
          id: refPid.isNotEmpty ? refPid : 'ref_pat_${ref.id}',
          name: ref.referredPatientName.trim(),
          phone: raw10.isNotEmpty ? raw10 : ref.referredPatientMobile,
          email: '',
          age: ref.referredPatientAge,
          gender: ref.referredPatientGender,
          city: ref.referredPatientCity,
          pincode: ref.referredPatientPincode,
          address: ref.referredPatientLocation,
          emergencyContact: ref.clinicalComplaint,
        );
      }
    }

    final result = associatedMap.values.toList()
      ..sort((a, b) =>
          a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase()));
    return result;
  }

  /// Returns true for client-generated synthetic patient IDs (e.g. `ref_pat_...`, `assoc_...`)
  /// that must never be transmitted as persisted `users.id` UUIDs.
  static bool isSyntheticPatientId(String? rawId) {
    final lower = (rawId ?? '').trim().toLowerCase();
    return lower.startsWith('ref_pat_') || lower.startsWith('assoc_');
  }

  /// Submit a new Patient Referral (supports Patient Referrer and Dentist Referrer)
  Future<Map<String, dynamic>> submitPatientReferral({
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
    try {
      // Client-side guard: block submitting referrals involving known deleted doctor or patient accounts
      final cleanTargetDocId = doctorId.trim();
      if (cleanTargetDocId.isNotEmpty) {
        final matchedDeletedDoc =
            [..._allDoctors, ..._doctorFavouriteDoctors].any(
          (d) =>
              d.isAccountDeleted &&
              (d.id.trim() == cleanTargetDocId ||
                  (d.userId.trim().isNotEmpty &&
                      d.userId.trim() == cleanTargetDocId)),
        );
        if (matchedDeletedDoc) {
          return {
            'success': false,
            'code': 'DOCTOR_ACCOUNT_DELETED',
            'message':
                'Selected doctor account has been deleted and cannot receive referrals.',
          };
        }
      }
      final cleanTargetPatientId = isSyntheticPatientId(referredPatientId)
          ? ''
          : (referredPatientId ?? '').trim();
      final effectiveReferredPatientId =
          cleanTargetPatientId.isNotEmpty ? cleanTargetPatientId : null;
      final cleanTargetDigits =
          referredPatientMobile.replaceAll(RegExp(r'[^0-9]'), '');
      final cleanTargetPhone10 = cleanTargetDigits.length >= 10
          ? cleanTargetDigits.substring(cleanTargetDigits.length - 10)
          : cleanTargetDigits;
      final matchedDeletedPatient =
          [..._doctorOwnedPatients, ..._allPatients].any((p) {
        if (!p.isAccountDeleted) return false;
        if (cleanTargetPatientId.isNotEmpty &&
            p.id.trim() == cleanTargetPatientId) {
          return true;
        }
        final pDigits = p.phone.replaceAll(RegExp(r'[^0-9]'), '');
        final p10 = pDigits.length >= 10
            ? pDigits.substring(pDigits.length - 10)
            : pDigits;
        return cleanTargetPhone10.length >= 10 && p10 == cleanTargetPhone10;
      });
      if (matchedDeletedPatient) {
        return {
          'success': false,
          'code': 'PATIENT_ACCOUNT_DELETED',
          'message':
              'Selected patient account has been deleted and cannot be referred.',
        };
      }

      final authUser = SupabaseService.safeCurrentUser;
      final sess = SessionService().currentSession;
      final sessRoleLower = (sess?.role ?? '').trim().toLowerCase();
      final isDoctorSession =
          sessRoleLower == 'dentist' || sessRoleLower == 'doctor';
      final isPatientSession = sessRoleLower == 'patient';
      final isClinicSession = sessRoleLower == 'clinic' ||
          sessRoleLower == 'clinic_admin' ||
          sessRoleLower == 'clinic_manager';
      final doc = isDoctorSession ? currentDoctor : null;

      // Resolve referrerId strictly from the authenticated active session (NEVER leak stale currentDoctor into Patient/Clinic referrals!)
      final String? referrerId;
      if (referrerPatientId != null && referrerPatientId.isNotEmpty) {
        referrerId = referrerPatientId;
      } else if (sess != null && sess.userId.trim().isNotEmpty) {
        if (isDoctorSession &&
            doc != null &&
            doc.userId.trim().isNotEmpty &&
            (doc.userId.trim() == sess.userId.trim() ||
                doc.id.trim() == sess.userId.trim())) {
          referrerId = doc.userId.trim();
        } else {
          referrerId = sess.userId.trim();
        }
      } else if (isPatientSession && currentPatient.id.isNotEmpty) {
        referrerId = currentPatient.id;
      } else if (isDoctorSession && doc != null && doc.userId.isNotEmpty) {
        referrerId = doc.userId;
      } else if (!isClinicSession && currentPatient.id.isNotEmpty) {
        referrerId = currentPatient.id;
      } else {
        referrerId = authUser?.id;
      }

      final res = await ApiService().createPatientReferral(
        referredPatientName: referredPatientName,
        referredPatientMobile: referredPatientMobile,
        referredPatientEmail: referredPatientEmail,
        referredPatientId: effectiveReferredPatientId,
        referredPatientAge: referredPatientAge,
        referredPatientGender: referredPatientGender,
        referredPatientCity: referredPatientCity,
        referredPatientPincode: referredPatientPincode,
        referredPatientLocation: referredPatientLocation,
        requiredSpecialist: requiredSpecialist,
        clinicalComplaint: clinicalComplaint,
        referralReason: referralReason,
        notes: notes,
        doctorId: doctorId,
        clinicId: clinicId,
        referrerPatientId: referrerId,
        doctorName: doctorName,
        doctorClinicName: doctorClinicName,
        doctorLocation: doctorLocation,
        doctorCity: doctorCity,
        doctorPincode: doctorPincode,
        doctorPhone: doctorPhone,
        preferredDate: preferredDate,
        preferredTime: preferredTime,
        consultationMode: consultationMode,
        sendWhatsApp: whatsappConsent ?? sendWhatsApp,
        whatsappConsent: whatsappConsent ?? sendWhatsApp,
        isFriendReferral: isFriendReferral,
        autoCreateReferredPatient: autoCreateReferredPatient,
      );

      if (res['success'] == true && res['referral'] != null) {
        try {
          final rawRef = Map<String, dynamic>.from(res['referral']);
          final isClinicSender = SessionService()
                      .currentSession
                      ?.role
                      .toLowerCase()
                      .contains('clinic') ==
                  true ||
              (rawRef['referrerType'] ?? '').toString().toLowerCase() ==
                  'clinic';
          if (isClinicSender &&
              (rawRef['direction'] ?? '').toString().isEmpty) {
            rawRef['direction'] = 'outgoing';
          }
          final newRef = PatientReferral.fromJson(rawRef);
          _myCreatedPatientReferrals.removeWhere((r) => r.id == newRef.id);
          _myCreatedPatientReferrals.insert(0, newRef);
          if (isClinicSender) {
            _clinicPatientReferrals.removeWhere((r) => r.id == newRef.id);
            _clinicPatientReferrals.insert(0, newRef);
          }
          _adminPatientReferrals.removeWhere((r) => r.id == newRef.id);
          _adminPatientReferrals.insert(0, newRef);
          if (doc != null &&
              (newRef.doctorId == doc.id || newRef.doctorId == doc.userId)) {
            _doctorReceivedPatientReferrals
                .removeWhere((r) => r.id == newRef.id);
            _doctorReceivedPatientReferrals.insert(0, newRef);
          }

          // Only add referred patient to _allPatients when legacy clinical auto-creation is enabled
          if (!isFriendReferral && autoCreateReferredPatient) {
            final cleanPhone =
                referredPatientMobile.replaceAll(RegExp(r'[^0-9]'), '');
            final raw10 = cleanPhone.length >= 10
                ? cleanPhone.substring(cleanPhone.length - 10)
                : cleanPhone;
            final alreadyInList = _allPatients.any((p) =>
                (p.phone.isNotEmpty && p.phone.contains(raw10)) ||
                (p.name.toLowerCase() ==
                    referredPatientName.trim().toLowerCase()));
            if (!alreadyInList) {
              _allPatients.insert(
                0,
                PatientProfile(
                  id: newRef.referredPatientId ??
                      'pat_${DateTime.now().millisecondsSinceEpoch}',
                  name: referredPatientName.trim(),
                  phone: raw10,
                  email: referredPatientEmail.trim().isNotEmpty
                      ? referredPatientEmail.trim()
                      : 'user_$raw10@dentaguru.internal',
                  age: referredPatientAge.trim(),
                  gender: referredPatientGender.trim(),
                  city: referredPatientCity.trim(),
                  pincode: referredPatientPincode.trim(),
                  address: referredPatientLocation.trim(),
                ),
              );
            }
          }
          notifyListeners();
          final notifRole = isDoctorSession
              ? 'Dentist'
              : (isClinicSession ? 'Clinic' : 'Patient');
          syncNotificationsFromApi(role: notifRole);
        } catch (_) {}
      }

      return res;
    } catch (e) {
      return {'success': false, 'message': e.toString()};
    }
  }

  void _applyReferralStatusLocally(
    String referralId, {
    required String status,
    String? rejectionReason,
  }) {
    final pools = [
      _doctorReceivedPatientReferrals,
      _myCreatedPatientReferrals,
      _receivedForMePatientReferrals,
      _clinicPatientReferrals,
      _adminPatientReferrals,
    ];
    bool updatedAny = false;
    final linkedApptIds = <String>{};
    for (final list in pools) {
      for (int i = 0; i < list.length; i++) {
        if (list[i].id == referralId) {
          final old = list[i];
          final merged = old.toJson()
            ..['status'] = status
            ..['rejectionReason'] = status == 'Rejected' ? rejectionReason : null
            ..['updatedAt'] = DateTime.now().toIso8601String();
          if (status.trim().toLowerCase() == 'completed') {
            final aid = (old.appointmentId ?? '').trim();
            if (aid.isNotEmpty) {
              linkedApptIds.add(aid);
              merged['appointmentStatus'] = 'COMPLETED';
            }
          }
          list[i] = PatientReferral.fromJson(merged);
          updatedAny = true;
        }
      }
    }
    if (status.trim().toLowerCase() == 'completed' && linkedApptIds.isNotEmpty) {
      final nowIso = DateTime.now().toIso8601String();
      for (final req in _requests) {
        if (linkedApptIds.contains(req.id)) {
          final upper = req.status.trim().toUpperCase();
          if (upper != 'COMPLETED' &&
              upper != 'CANCELLED' &&
              upper != 'CANCELED' &&
              upper != 'REJECTED') {
            req.status = 'COMPLETED';
            req.actualEndAt = nowIso;
            req.delayMinutes = 0;
            updatedAny = true;
          }
        }
      }
    }
    if (updatedAny) {
      notifyListeners();
    }
  }

  bool _canCurrentRoleMutateReferralStatus() {
    final role =
        (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (role == 'patient') return false;
    if (role == 'dentist' ||
        role == 'doctor' ||
        role == 'clinic' ||
        role == 'clinic_admin' ||
        role == 'clinic_manager' ||
        role == 'admin' ||
        role == 'sub-admin' ||
        role == 'subadmin' ||
        role == 'superadmin') {
      return true;
    }
    return _isDentistMode ||
        _isClinicMode ||
        _isAdminMode ||
        _isSubAdminMode ||
        currentDoctor != null;
  }

  /// Doctor Accepts Referral
  String? _lastReferralAcceptError;
  String? get lastReferralAcceptError => _lastReferralAcceptError;

  PatientReferral? _lastAcceptedReferral;
  PatientReferral? get lastAcceptedReferral => _lastAcceptedReferral;

  void _replaceReferralRecordLocally(PatientReferral updated) {
    void replaceIn(List<PatientReferral> list) {
      final idx = list.indexWhere((r) => r.id == updated.id);
      if (idx != -1) list[idx] = updated;
    }

    replaceIn(_doctorReceivedPatientReferrals);
    replaceIn(_myCreatedPatientReferrals);
    replaceIn(_receivedForMePatientReferrals);
    replaceIn(_clinicPatientReferrals);
    replaceIn(_adminPatientReferrals);
    notifyListeners();
  }

  Future<bool> acceptPatientReferralByDoctor(
    String referralId, {
    String? confirmedDate,
    String? confirmedTimeSlot,
    String? consultationMode,
  }) async {
    _lastReferralAcceptError = null;
    _lastAcceptedReferral = null;
    if (!_canCurrentRoleMutateReferralStatus()) {
      debugPrint(
          'Blocked referral accept attempt from non-doctor/patient session.');
      _lastReferralAcceptError = 'Not authorized to accept referrals.';
      return false;
    }
    try {
      final res = await ApiService().acceptPatientReferral(
        referralId,
        confirmedDate: confirmedDate,
        confirmedTimeSlot: confirmedTimeSlot,
        consultationMode: consultationMode,
      );
      if (res['success'] == true) {
        if (res['referral'] is Map) {
          try {
            final parsed = PatientReferral.fromJson(
                Map<String, dynamic>.from(res['referral'] as Map));
            _lastAcceptedReferral = parsed;
            _replaceReferralRecordLocally(parsed);
            return true;
          } catch (_) {}
        }
        _applyReferralStatusLocally(referralId, status: 'Accepted');
        return true;
      }
      _lastReferralAcceptError =
          res['message']?.toString() ?? 'Could not accept referral.';
    } catch (e) {
      debugPrint('Error accepting referral: $e');
      _lastReferralAcceptError = 'Error accepting referral: $e';
    }
    return false;
  }

  /// Fetches credential-free WhatsApp Business API readiness from backend.
  Future<Map<String, dynamic>> getWhatsAppConfigStatus() {
    return ApiService().getWhatsAppConfigStatus();
  }

  /// Sends the accepted-referral WhatsApp appointment confirmation via secure backend API
  /// (or logs manual WhatsApp fallback with `deliveryMode: 'manual_fallback'`)
  /// and updates local referral lists with the truthful provider status.
  Future<Map<String, dynamic>> sendAcceptedReferralWhatsApp(
    String referralId, {
    String? customMessage,
    bool whatsappConsent = true,
    String? deliveryMode,
  }) async {
    final res = await ApiService().sendReferralWhatsAppNotification(
      referralId,
      messageType: 'accepted',
      customMessage: customMessage,
      whatsappConsent: whatsappConsent,
      deliveryMode: deliveryMode,
    );
    if (res['referral'] is Map) {
      try {
        final parsed = PatientReferral.fromJson(
            Map<String, dynamic>.from(res['referral'] as Map));
        _replaceReferralRecordLocally(parsed);
      } catch (_) {}
    }
    return res;
  }

  /// Doctor Rejects Referral
  Future<bool> rejectPatientReferralByDoctor(String referralId,
      {String? rejectionReason}) async {
    if (!_canCurrentRoleMutateReferralStatus()) {
      debugPrint(
          'Blocked referral reject attempt from non-doctor/patient session.');
      return false;
    }
    try {
      final res = await ApiService()
          .rejectPatientReferral(referralId, rejectionReason: rejectionReason);
      if (res['success'] == true) {
        _applyReferralStatusLocally(referralId,
            status: 'Rejected', rejectionReason: rejectionReason);
        return true;
      }
    } catch (e) {
      debugPrint('Error rejecting referral: $e');
    }
    return false;
  }

  /// Update Patient Referral status across all 5 statuses (Pending, Accepted, Rejected, Contacted, Completed)
  Future<bool> updatePatientReferralStatus(
    String referralId, {
    required String status,
    String? reason,
  }) async {
    if (!_canCurrentRoleMutateReferralStatus()) {
      debugPrint(
          'Blocked referral status update attempt from non-doctor/patient session.');
      return false;
    }
    if (status.trim().toLowerCase() == 'completed') {
      final allKnown = [
        ..._doctorReceivedPatientReferrals,
        ..._receivedForMePatientReferrals,
        ..._clinicPatientReferrals,
        ..._myCreatedPatientReferrals,
        ..._adminPatientReferrals,
      ];
      final match = allKnown.where((r) => r.id == referralId).firstOrNull;
      if (match != null) {
        final rawDate = match.appointmentDate.trim().isNotEmpty
            ? match.appointmentDate
            : match.preferredAppointmentDate;
        final rawTime = match.appointmentTime.trim().isNotEmpty
            ? match.appointmentTime
            : match.preferredAppointmentTime;
        final check = BookingRulesConfig.validateCanMarkCompleted(
          rawDate: rawDate,
          rawTime: rawTime,
        );
        if (!check.allowed) {
          debugPrint('Blocked early referral completion: ${check.message}');
          return false;
        }
      }
    }
    try {
      final res = await ApiService().updatePatientReferralStatus(referralId,
          status: status, reason: reason);
      if (res['success'] == true) {
        _applyReferralStatusLocally(referralId,
            status: status, rejectionReason: reason);
        return true;
      }
    } catch (e) {
      debugPrint('Error updating referral status: $e');
    }
    return false;
  }

  /// Delete a Patient Referral permanently across backend and all local caches
  Future<bool> deletePatientReferral(String referralId) async {
    final cleanId = referralId.trim();
    if (cleanId.isEmpty) return false;
    try {
      final res = await ApiService().deletePatientReferral(cleanId);
      if (res['success'] == true) {
        _myCreatedPatientReferrals.removeWhere((r) => r.id == cleanId);
        _doctorReceivedPatientReferrals.removeWhere((r) => r.id == cleanId);
        _receivedForMePatientReferrals.removeWhere((r) => r.id == cleanId);
        _clinicPatientReferrals.removeWhere((r) => r.id == cleanId);
        _adminPatientReferrals.removeWhere((r) => r.id == cleanId);
        _myReferrals.removeWhere((r) => r.id == cleanId);
        _adminReferrals.removeWhere((r) => r.id == cleanId);
        _appNotifications
            .removeWhere((n) => n.id == 'ref_$cleanId' || n.id == cleanId);
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Error deleting patient referral: $e');
      return false;
    }
  }

  Future<void> syncAdminReferralsFromApi() async {
    try {
      final res = await ApiService().fetchAllReferralsAdmin();
      if (res['success'] == true && res['referrals'] is List) {
        final list = res['referrals'] as List;
        final seenRefIds = <String>{};
        final uniqueRaw = <Map<String, dynamic>>[];
        for (final r in list) {
          if (r is! Map) continue;
          final map = Map<String, dynamic>.from(r);
          final id = (map['id'] ?? map['_id'] ?? '').toString().trim();
          if (id.isNotEmpty && !seenRefIds.add(id)) continue;
          uniqueRaw.add(map);
        }
        _adminPatientReferrals =
            uniqueRaw.map((r) => PatientReferral.fromJson(r)).toList();
        _adminReferrals =
            uniqueRaw.map((r) => ReferralItem.fromJson(r)).toList();
      }
      final analyticsRes = await ApiService().fetchAdminReferralAnalytics();
      if (analyticsRes['success'] == true &&
          analyticsRes['analytics'] != null) {
        _adminReferralAnalytics = AdminReferralAnalytics.fromJson(
            Map<String, dynamic>.from(analyticsRes['analytics']));
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Error in syncAdminReferralsFromApi: $e');
    }
  }

  /// Returns notifications filtered for the given role & currently logged-in user
  List<AppNotificationModel> getNotificationsForRole(String role,
      {String? clinicId, String? clinicName}) {
    final normRole = role.trim().toLowerCase();
    final isAdminRole = normRole == 'admin' ||
        normRole == 'sub-admin' ||
        normRole == 'subadmin';
    final isDoctorRole = normRole == 'dentist' || normRole == 'doctor';
    final isClinicRole = normRole == 'clinic' ||
        normRole == 'clinic_admin' ||
        normRole == 'clinic_manager';
    final isPatientRole = normRole == 'patient';

    final sess = SessionService().currentSession;
    final candidateIds = <String>{
      if (sess != null && sess.userId.trim().isNotEmpty) sess.userId.trim(),
      if (_safeAuthUserId != null && _safeAuthUserId!.trim().isNotEmpty)
        _safeAuthUserId!.trim(),
    };

    if (isDoctorRole) {
      if (currentDoctor != null) {
        if (currentDoctor!.id.isNotEmpty) candidateIds.add(currentDoctor!.id);
        if (currentDoctor!.userId.isNotEmpty) {
          candidateIds.add(currentDoctor!.userId);
        }
        if (currentDoctor!.name.isNotEmpty) {
          candidateIds.add(currentDoctor!.name);
        }
      }
      for (final d in _allDoctors) {
        if (candidateIds.contains(d.id) ||
            (d.userId.isNotEmpty && candidateIds.contains(d.userId))) {
          if (d.id.isNotEmpty) candidateIds.add(d.id);
          if (d.userId.isNotEmpty) candidateIds.add(d.userId);
        }
      }
    } else if (isClinicRole) {
      final resolved = resolveClinic(explicitClinicName: clinicName);
      if (clinicId != null && clinicId.trim().isNotEmpty) {
        candidateIds.add(clinicId.trim());
      }
      if (_authenticatedClinicId.isNotEmpty) {
        candidateIds.add(_authenticatedClinicId);
      }
      if (resolved != null) {
        if (resolved.id.isNotEmpty) candidateIds.add(resolved.id);
        if (resolved.userId.isNotEmpty) candidateIds.add(resolved.userId);
        if (resolved.clinicName.isNotEmpty) {
          candidateIds.add(resolved.clinicName);
        }
      }
      if (clinicName != null && clinicName.trim().isNotEmpty) {
        candidateIds.add(clinicName.trim());
      }
      if (_authenticatedClinicName.isNotEmpty) {
        candidateIds.add(_authenticatedClinicName);
      }
    } else if (isPatientRole) {
      if (currentPatient.id.trim().isNotEmpty) {
        candidateIds.add(currentPatient.id.trim());
      }
    } else if (isAdminRole) {
      if (_subAdminId.isNotEmpty) candidateIds.add(_subAdminId);
      candidateIds.add('ALL_ADMINS');
    }

    final candidateLower = candidateIds
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();

    return _appNotifications.where((n) {
      final nRole = n.recipientRole.trim().toLowerCase();
      final nRec = n.recipientId.trim();
      final nRecLower = nRec.toLowerCase();
      final nRecUpper = nRec.toUpperCase();

      if (isAdminRole) {
        return nRole == 'admin' ||
            nRole == 'sub-admin' ||
            nRole == 'subadmin' ||
            nRole == 'sub_admin' ||
            nRole == 'coordinator' ||
            nRole == 'district_coordinator' ||
            nRecUpper == 'ALL_ADMINS' ||
            nRecUpper == 'ALL_COORDINATORS' ||
            (nRole == 'all' &&
                (nRecUpper == 'ALL' ||
                    nRecUpper == 'ALL_ADMINS' ||
                    nRecUpper == 'ALL_COORDINATORS'));
      }
      if (isDoctorRole) {
        final roleMatch =
            nRole == 'dentist' || nRole == 'doctor' || nRole == 'all';
        if (!roleMatch) return false;
        if (nRecUpper == 'ALL') return true;
        if (candidateLower.isEmpty) return false;
        return candidateLower.contains(nRecLower);
      }
      if (isClinicRole) {
        final roleMatch = nRole == 'clinic' ||
            nRole == 'clinic_admin' ||
            nRole == 'clinic_manager' ||
            nRole == 'all';
        if (!roleMatch) return false;
        if (nRecUpper == 'ALL_CLINICS') return true;
        if (candidateLower.isEmpty) return false;
        return candidateLower.contains(nRecLower);
      }
      if (isPatientRole) {
        // Strict patient-ID isolation: unregistered users (no patient ID) and wildcard 'ALL' rows are never shown
        if (candidateLower.isEmpty) return false;
        if (nRec.isEmpty || nRecUpper == 'ALL') return false;
        final roleMatch = nRole == 'patient' || nRole == 'all';
        if (!roleMatch) return false;
        return candidateLower.contains(nRecLower);
      }
      return nRole == normRole || candidateLower.contains(nRecLower);
    }).toList();
  }

  /// Test hook: seed in-memory notifications without calling live backend APIs.
  @visibleForTesting
  void seedNotificationsForTesting(List<AppNotificationModel> items) {
    _appNotifications
      ..clear()
      ..addAll(items);
    notifyListeners();
  }

  /// Returns the count of unread notifications strictly for the given role & authenticated user.
  int getUnreadNotificationCountForRole(
    String role, {
    String? clinicId,
    String? clinicName,
  }) {
    return getNotificationsForRole(
      role,
      clinicId: clinicId,
      clinicName: clinicName,
    ).where((n) => !n.isRead).length;
  }

  String _resolveActiveNotificationRole({String? explicitRole}) {
    if (explicitRole != null && explicitRole.trim().isNotEmpty) {
      return explicitRole.trim();
    }
    // Authoritative active session role MUST take precedence over stale legacy mode flags or cached currentDoctor
    final sessRole = (SessionService().currentSession?.role ?? '').trim();
    final lower = sessRole.toLowerCase();
    if (lower.isNotEmpty) {
      if (lower.contains('sub-admin') ||
          lower.contains('subadmin') ||
          lower.contains('sub_admin') ||
          lower.contains('coordinator')) {
        return 'Sub-Admin';
      }
      if (lower.contains('admin')) return 'Admin';
      if (lower.contains('clinic')) return 'Clinic';
      if (lower == 'dentist' || lower == 'doctor') return 'Dentist';
      if (lower == 'patient') return 'Patient';
    }
    if (_isSubAdminMode) return 'Sub-Admin';
    if (_isAdminMode) return 'Admin';
    if (_isClinicMode) return 'Clinic';
    if (_isDentistMode || currentDoctor != null) return 'Dentist';
    return 'Patient';
  }

  String _resolveActiveNotificationUserId(String effectiveRole,
      {String? explicitUserId}) {
    if (explicitUserId != null && explicitUserId.trim().isNotEmpty) {
      return explicitUserId.trim();
    }
    final sess = SessionService().currentSession;
    final authUserId = _safeAuthUserId;
    final norm = effectiveRole.trim().toLowerCase();
    if (norm == 'dentist' || norm == 'doctor') {
      if (currentDoctor?.id.isNotEmpty == true) return currentDoctor!.id;
      if (currentDoctor?.userId.isNotEmpty == true) {
        return currentDoctor!.userId;
      }
      return (sess?.userId ?? authUserId ?? '').trim();
    }
    if (norm == 'clinic' || norm == 'clinic_admin' || norm == 'clinic_manager') {
      final resolved = resolveClinic();
      if (resolved != null && resolved.id.isNotEmpty) return resolved.id;
      if (_authenticatedClinicId.isNotEmpty) return _authenticatedClinicId;
      return (sess?.userId ?? authUserId ?? '').trim();
    }
    if (norm.contains('admin')) {
      if (_subAdminId.isNotEmpty) return _subAdminId;
      return (sess?.userId ?? authUserId ?? '').trim();
    }
    if (currentPatient.id.trim().isNotEmpty) return currentPatient.id.trim();
    return (sess?.userId ?? authUserId ?? '').trim();
  }

  /// Synchronizes the OS home-screen app icon badge with the authenticated user's
  /// actual unread notification count (or clears it if unauthenticated / 0 unread).
  Future<void> syncAppIconBadge({
    String? role,
    String? userId,
    String? clinicId,
    String? clinicName,
    bool force = false,
  }) async {
    final effectiveRole = _resolveActiveNotificationRole(explicitRole: role);
    final effectiveUserId = _resolveActiveNotificationUserId(
      effectiveRole,
      explicitUserId: userId,
    );
    final isAdminRole = effectiveRole.toLowerCase().contains('admin');
    final sess = SessionService().currentSession;

    if (!isAdminRole &&
        effectiveUserId.isEmpty &&
        (sess == null || sess.userId.trim().isEmpty)) {
      await AppBadgeService().clearBadge(clearActiveUser: false);
      return;
    }

    final unreadCount = getUnreadNotificationCountForRole(
      effectiveRole,
      clinicId: clinicId,
      clinicName: clinicName,
    );

    // Register Doctor/Clinic entity ID as an alias of the authenticated session
    // so AppBadgeService never drops badge updates when dentists.id/clinics.id != users.id.
    final roleLower = effectiveRole.trim().toLowerCase();
    if (roleLower == 'dentist' || roleLower == 'doctor') {
      final docId = currentDoctor?.id.trim() ?? '';
      if (docId.isNotEmpty) {
        await AppBadgeService().addActiveUserAlias(docId);
      }
    } else if (roleLower == 'clinic' ||
        roleLower == 'clinic_admin' ||
        roleLower == 'clinic_manager') {
      final resolvedClinicId =
          (clinicId ?? resolveClinic()?.id ?? _authenticatedClinicId).trim();
      if (resolvedClinicId.isNotEmpty) {
        await AppBadgeService().addActiveUserAlias(resolvedClinicId);
      }
    }

    await AppBadgeService().updateBadgeCount(
      unreadCount,
      userId: effectiveUserId,
      role: effectiveRole,
      force: force,
    );
  }

  /// Sync In-App Notifications from DB & synthesize dynamic consultation/referral alerts
  Future<void> syncNotificationsFromApi(
      {String? role, String? userId, bool forceRefresh = false}) {
    final key =
        'notifications_${(role ?? '').trim().toLowerCase()}_${(userId ?? '').trim().toLowerCase()}';
    if (forceRefresh) {
      return _runSyncNotificationsFromApi(role: role, userId: userId);
    }
    return _dedupSync(
        key, () => _runSyncNotificationsFromApi(role: role, userId: userId));
  }

  Future<void> _runSyncNotificationsFromApi(
      {String? role, String? userId}) async {
    try {
      final authUser = SupabaseService.safeCurrentUser;
      final sess = SessionService().currentSession;

      final effectiveRole = _resolveActiveNotificationRole(explicitRole: role);

      String? effectiveUserId = userId;
      if (effectiveUserId == null || effectiveUserId.trim().isEmpty) {
        if (effectiveRole == 'Dentist' || effectiveRole == 'Doctor') {
          effectiveUserId = (currentDoctor?.id.isNotEmpty == true)
              ? currentDoctor!.id
              : ((currentDoctor?.userId.isNotEmpty == true)
                  ? currentDoctor!.userId
                  : (sess?.userId ?? authUser?.id));
        } else if (effectiveRole == 'Clinic' ||
            effectiveRole == 'clinic_admin' ||
            effectiveRole == 'clinic_manager') {
          final resolved = resolveClinic();
          effectiveUserId = (resolved != null && resolved.id.isNotEmpty)
              ? resolved.id
              : (_authenticatedClinicId.isNotEmpty
                  ? _authenticatedClinicId
                  : (sess?.userId ?? authUser?.id));
        } else if (effectiveRole == 'Admin' || effectiveRole == 'Sub-Admin') {
          effectiveUserId = _subAdminId.isNotEmpty
              ? _subAdminId
              : (sess?.userId ?? authUser?.id);
        } else {
          // Prefer authoritative restored session userId for Patient role so stale profile cache can never mismatch
          effectiveUserId = (sess?.userId.trim().isNotEmpty == true)
              ? sess!.userId.trim()
              : (currentPatient.id.isNotEmpty
                  ? currentPatient.id
                  : authUser?.id);
        }
      }

      final String cleanEffectiveUserId = (effectiveUserId ?? '').trim();
      final bool isPatientSync = effectiveRole.toLowerCase() == 'patient';
      if (isPatientSync &&
          (cleanEffectiveUserId.isEmpty ||
              cleanEffectiveUserId.toUpperCase() == 'ALL')) {
        _appNotifications.removeWhere(
            (n) => n.recipientRole.trim().toLowerCase() == 'patient');
        _saveToStorage();
        notifyListeners();
        await AppBadgeService().clearBadge(clearActiveUser: false);
        return;
      }

      final rawList = await _api.fetchNotifications(
        role: effectiveRole,
        userId: cleanEffectiveUserId,
      );

      // Do not wipe existing valid notifications on transient network/500 failure
      if (rawList.isEmpty && !_api.lastFetchNotificationsSucceeded) {
        return;
      }

      final Map<String, AppNotificationModel> notifMap = {};
      final String activeRoleLower = effectiveRole.trim().toLowerCase();
      final bool isDoctorSync =
          activeRoleLower == 'dentist' || activeRoleLower == 'doctor';
      final bool isClinicSync = activeRoleLower == 'clinic' ||
          activeRoleLower == 'clinic_admin' ||
          activeRoleLower == 'clinic_manager';
      final bool isAdminSync = activeRoleLower.contains('admin') ||
          activeRoleLower.contains('coordinator');

      // 1. Replace cached notifications belonging to the currently active role so account switches never leak stale alerts
      for (final n in _appNotifications) {
        if (n.id.isEmpty) continue;
        final nRoleLower = n.recipientRole.trim().toLowerCase();
        if (nRoleLower == 'all') continue;
        if (isPatientSync && nRoleLower == 'patient') continue;
        if (isDoctorSync && (nRoleLower == 'dentist' || nRoleLower == 'doctor')) {
          continue;
        }
        if (isClinicSync &&
            (nRoleLower == 'clinic' ||
                nRoleLower == 'clinic_admin' ||
                nRoleLower == 'clinic_manager')) {
          continue;
        }
        if (isAdminSync &&
            (nRoleLower.contains('admin') ||
                nRoleLower.contains('coordinator'))) {
          continue;
        }
        notifMap[n.id] = n;
      }

      // 2. Add/update authoritative notifications persisted by Backend / Supabase (never fabricate synthetic REF-NOTIF/REQ-NOTIF rows)
      for (final item in rawList) {
        try {
          final id = item['id']?.toString() ??
              'NOTIF-${DateTime.now().millisecondsSinceEpoch}';
          final rRole = item['recipient_role']?.toString() ?? effectiveRole;
          final rId = item['recipient_id']?.toString() ??
              item['user_id']?.toString() ??
              '';
          final title = item['title']?.toString() ?? 'GS HEALTH Notification';
          final message = item['message']?.toString() ?? '';
          final serverIsRead = item['read'] == true || item['is_read'] == true;
          if (serverIsRead) {
            _localConfirmedReadNotificationIds.remove(id);
          }
          final isRead = serverIsRead ||
              _pendingReadNotificationIds.contains(id) ||
              _localConfirmedReadNotificationIds.contains(id);
          final type = (item['type'] ?? '').toString();
          final referralId = (item['referral_id'] ?? item['referralId'] ?? '').toString();
          final ts = item['created_at'] != null
              ? (DateTime.tryParse(item['created_at'].toString()) ??
                  DateTime.now())
              : DateTime.now();

          notifMap[id] = AppNotificationModel(
            id: id,
            recipientRole: rRole,
            recipientId: rId,
            title: title,
            message: message,
            timestamp: ts,
            isRead: isRead,
            type: type,
            referralId: referralId,
          );
        } catch (_) {}
      }

      _appNotifications.clear();
      final sortedList = notifMap.values.toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      // Deduplicate notifications with identical role, recipient, title, and message within the same minute
      final seenKeys = <String>{};
      for (final n in sortedList) {
        final minuteBucket = n.timestamp.toIso8601String().substring(0, 16);
        final key =
            '${n.recipientRole}|${n.recipientId}|${n.title}|${n.message}|$minuteBucket';
        if (seenKeys.contains(key)) continue;
        seenKeys.add(key);
        _appNotifications.add(n);
      }
      _saveToStorage();
      notifyListeners();
      unawaited(
        syncAppIconBadge(
          role: effectiveRole,
          userId: cleanEffectiveUserId,
          force: true,
        ).catchError((_) {}),
      );
    } catch (e) {
      debugPrint('Error in syncNotificationsFromApi: $e');
    }
  }

  final Set<String> _pendingReadNotificationIds = {};
  final Set<String> _localConfirmedReadNotificationIds = {};

  bool _isLocalSyntheticNotificationId(String id) {
    final trimmed = id.trim();
    return trimmed.isEmpty ||
        trimmed.startsWith('NOTIF-') ||
        trimmed.startsWith('REF-NOTIF-') ||
        trimmed.startsWith('REQ-NOTIF-');
  }

  /// Mark single notification as read with optimistic UI update, duplicate guard,
  /// stale-sync protection, and rollback on backend failure.
  Future<bool> markNotificationRead(String notifId) async {
    final cleanId = notifId.trim();
    if (cleanId.isEmpty) return false;
    final idx = _appNotifications.indexWhere((n) => n.id == cleanId);
    if (idx == -1) return false;
    if (_appNotifications[idx].isRead) return true;
    if (_pendingReadNotificationIds.contains(cleanId)) return true;

    final targetRole = _appNotifications[idx].recipientRole;
    _appNotifications[idx].isRead = true;
    _pendingReadNotificationIds.add(cleanId);
    notifyListeners();
    _saveToStorage();
    unawaited(FirebaseService.cancelLocalNotification(cleanId));
    await syncAppIconBadge(
      role: targetRole.trim().isNotEmpty ? targetRole : null,
      force: true,
    );

    if (_isLocalSyntheticNotificationId(cleanId)) {
      _pendingReadNotificationIds.remove(cleanId);
      _localConfirmedReadNotificationIds.add(cleanId);
      return true;
    }

    final ok = await _api.markNotificationAsRead(cleanId);
    _pendingReadNotificationIds.remove(cleanId);
    if (ok) {
      _localConfirmedReadNotificationIds.add(cleanId);
      return true;
    }

    // Roll back on API/network failure so UI never claims false persistence
    final rollbackIdx = _appNotifications.indexWhere((n) => n.id == cleanId);
    if (rollbackIdx != -1) {
      _appNotifications[rollbackIdx].isRead = false;
      notifyListeners();
      _saveToStorage();
      await syncAppIconBadge(
        role: targetRole.trim().isNotEmpty ? targetRole : null,
        force: true,
      );
    }
    return false;
  }

  /// Mark all notifications as read for a given role via a single read-all API call,
  /// with optimistic UI update, stale-sync protection, and rollback on failure.
  Future<bool> markAllNotificationsRead(
    String role, {
    String? clinicId,
    String? clinicName,
  }) async {
    final targetNotifs = getNotificationsForRole(
      role,
      clinicId: clinicId,
      clinicName: clinicName,
    );
    final previouslyUnreadIds = <String>[];
    for (final n in targetNotifs) {
      if (!n.isRead) {
        previouslyUnreadIds.add(n.id);
        n.isRead = true;
        _pendingReadNotificationIds.add(n.id);
      }
    }
    if (previouslyUnreadIds.isEmpty) return true;

    notifyListeners();
    _saveToStorage();
    unawaited(FirebaseService.cancelAllLocalNotifications());
    await syncAppIconBadge(
      role: role,
      clinicId: clinicId,
      clinicName: clinicName,
      force: true,
    );

    final hasServerIds =
        previouslyUnreadIds.any((id) => !_isLocalSyntheticNotificationId(id));
    if (!hasServerIds) {
      for (final id in previouslyUnreadIds) {
        _pendingReadNotificationIds.remove(id);
        _localConfirmedReadNotificationIds.add(id);
      }
      return true;
    }

    final sess = SessionService().currentSession;
    String? effectiveUserId;
    final lowerRole = role.toLowerCase();
    if (lowerRole == 'dentist' || lowerRole == 'doctor') {
      effectiveUserId = currentDoctor?.id.isNotEmpty == true
          ? currentDoctor!.id
          : (currentDoctor?.userId.isNotEmpty == true
              ? currentDoctor!.userId
              : sess?.userId);
    } else if (lowerRole == 'clinic' ||
        lowerRole == 'clinic_admin' ||
        lowerRole == 'clinic_manager') {
      final resolved = resolveClinic();
      effectiveUserId = (clinicId != null && clinicId.trim().isNotEmpty)
          ? clinicId.trim()
          : ((resolved != null && resolved.id.isNotEmpty)
              ? resolved.id
              : (_authenticatedClinicId.isNotEmpty
                  ? _authenticatedClinicId
                  : sess?.userId));
    } else if (lowerRole.contains('admin') || lowerRole.contains('coordinator')) {
      effectiveUserId = _subAdminId.isNotEmpty ? _subAdminId : sess?.userId;
    } else {
      effectiveUserId =
          currentPatient.id.isNotEmpty ? currentPatient.id : sess?.userId;
    }

    final ok = await _api.markAllNotificationsAsRead(
      role: role,
      userId: effectiveUserId,
    );
    for (final id in previouslyUnreadIds) {
      _pendingReadNotificationIds.remove(id);
      if (ok) {
        _localConfirmedReadNotificationIds.add(id);
      }
    }
    if (ok) return true;

    // Roll back unread status on API/network failure
    for (final n in _appNotifications) {
      if (previouslyUnreadIds.contains(n.id)) {
        n.isRead = false;
      }
    }
    notifyListeners();
    _saveToStorage();
    await syncAppIconBadge(
      role: role,
      clinicId: clinicId,
      clinicName: clinicName,
      force: true,
    );
    return false;
  }

  // ─────────────────────────────────────────────
  // DOCTOR AVAILABILITY STATE & API INTEGRATION
  // ─────────────────────────────────────────────
  final Map<String, DoctorAvailabilityModel> _availabilityCache = {};
  final Map<String, DoctorScheduleModel> _doctorScheduleCache = {};
  final Map<String, List<DoctorAvailabilityModel>> _blockedDatesCache = {};

  DoctorAvailabilityModel? getCachedAvailability(
      String doctorId, String dateStr) {
    return _availabilityCache['${doctorId}_$dateStr'];
  }

  DoctorScheduleModel? getCachedDoctorSchedule(String doctorId) {
    return _doctorScheduleCache[doctorId];
  }

  List<DoctorAvailabilityModel> getCachedBlockedDates(String doctorId) {
    return List.unmodifiable(_blockedDatesCache[doctorId] ?? const []);
  }

  /// Test hook: inject/seed availability record in widget tests without live backend
  @visibleForTesting
  void setTestAvailability(String doctorId, DoctorAvailabilityModel avail) {
    final dStr =
        avail.date.contains('T') ? avail.date.split('T').first : avail.date;
    _availabilityCache['${doctorId}_$dStr'] = avail;
    final current = List<DoctorAvailabilityModel>.from(
        _blockedDatesCache[doctorId] ?? const []);
    current.removeWhere((b) => b.date == dStr);
    if (avail.isBlocked) {
      current.add(avail);
      current.sort((a, b) => a.date.compareTo(b.date));
    }
    _blockedDatesCache[doctorId] = current;
    notifyListeners();
  }

  /// Helper: Generate time slots given start, end, duration and break period
  List<String> generateTimeSlots({
    String startTime = '09:00 AM',
    String endTime = '05:00 PM',
    int durationMinutes = 30,
    String? breakStartTime,
    String? breakEndTime,
  }) {
    int timeToMinutes(String timeStr) {
      final parts = timeStr.trim().split(' ');
      if (parts.length < 2) return 0;
      final timeParts = parts[0].split(':');
      int hours = int.tryParse(timeParts[0]) ?? 0;
      final minutes = int.tryParse(timeParts[1]) ?? 0;
      final period = parts[1].toUpperCase();
      if (period == 'PM' && hours < 12) hours += 12;
      if (period == 'AM' && hours == 12) hours = 0;
      return hours * 60 + minutes;
    }

    String minutesToTime(int totalMinutes) {
      int hours = (totalMinutes ~/ 60) % 24;
      final minutes = totalMinutes % 60;
      final period = hours >= 12 ? 'PM' : 'AM';
      if (hours > 12) hours -= 12;
      if (hours == 0) hours = 12;
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')} $period';
    }

    final start = timeToMinutes(startTime);
    final end = timeToMinutes(endTime);
    final duration = durationMinutes < 15 ? 30 : durationMinutes;
    if (start >= end) return [];

    final hasBreakRaw = breakStartTime != null &&
        breakEndTime != null &&
        breakStartTime.trim().isNotEmpty &&
        breakEndTime.trim().isNotEmpty;
    final breakStart = hasBreakRaw ? timeToMinutes(breakStartTime) : -1;
    final breakEnd = hasBreakRaw ? timeToMinutes(breakEndTime) : -1;
    final hasBreak = hasBreakRaw && breakEnd > breakStart;

    final slots = <String>[];
    int current = start;
    while (current + duration <= end) {
      final slotEnd = current + duration;
      final overlapsBreak = hasBreak &&
          ((current >= breakStart && current < breakEnd) ||
              (slotEnd > breakStart && slotEnd <= breakEnd) ||
              (current <= breakStart && slotEnd >= breakEnd));

      if (!overlapsBreak) {
        slots.add(minutesToTime(current));
      }
      current += duration;
    }
    return slots;
  }

  String _formatYmdLocal(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  /// Fetch persisted weekly schedule + blocked dates for a doctor
  Future<DoctorScheduleModel> getDoctorSchedule(String doctorId) async {
    if (doctorId.trim().isEmpty) return const DoctorScheduleModel();
    if (!_doctorScheduleCache.containsKey(doctorId)) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('dentaguru_doctor_schedules_v2');
        if (raw != null && raw.startsWith('{')) {
          final decoded = jsonDecode(raw);
          if (decoded is Map && decoded[doctorId] is Map) {
            _doctorScheduleCache[doctorId] = DoctorScheduleModel.fromJson(
              Map<String, dynamic>.from(decoded[doctorId] as Map),
            );
          }
        }
      } catch (_) {}
    }
    try {
      final res = await _api.fetchDoctorSchedule(dentistId: doctorId);
      if (res['success'] == true) {
        if (res['blockedDates'] is List) {
          final parsedBlocked = <DoctorAvailabilityModel>[];
          final seenDates = <String>{};
          for (final item in (res['blockedDates'] as List)) {
            if (item is Map) {
              final model = DoctorAvailabilityModel.fromJson(
                  Map<String, dynamic>.from(item));
              final dKey = model.date.split('T').first;
              if (dKey.isNotEmpty && !seenDates.contains(dKey)) {
                seenDates.add(dKey);
                parsedBlocked.add(model.copyWith(date: dKey, isBlocked: true));
              }
            }
          }
          parsedBlocked.sort((a, b) => a.date.compareTo(b.date));
          _blockedDatesCache[doctorId] = parsedBlocked;
        }
        if (res['schedule'] is Map) {
          final schedule = DoctorScheduleModel.fromJson(
              Map<String, dynamic>.from(res['schedule'] as Map));
          _doctorScheduleCache[doctorId] = schedule;
          _persistDoctorSchedulesToPrefs();
          notifyListeners();
          return schedule;
        }
      }
    } catch (e) {
      debugPrint('getDoctorSchedule notice: $e');
    }
    return _doctorScheduleCache[doctorId] ?? const DoctorScheduleModel();
  }

  /// Fetch all blocked dates / holidays for a doctor
  Future<List<DoctorAvailabilityModel>> getBlockedDates(String doctorId) async {
    if (doctorId.trim().isEmpty) return const [];
    try {
      final res = await _api.fetchBlockedDates(dentistId: doctorId);
      if (res['success'] == true && res['blockedDates'] is List) {
        final out = <DoctorAvailabilityModel>[];
        final seen = <String>{};
        for (final item in (res['blockedDates'] as List)) {
          if (item is Map) {
            final model = DoctorAvailabilityModel.fromJson(
                Map<String, dynamic>.from(item));
            final cleanDate = model.date.split('T').first;
            if (cleanDate.isNotEmpty && !seen.contains(cleanDate)) {
              seen.add(cleanDate);
              out.add(model.copyWith(date: cleanDate, isBlocked: true));
              _availabilityCache['${doctorId}_$cleanDate'] = model.copyWith(
                date: cleanDate,
                isBlocked: true,
                availableSlots: const [],
              );
            }
          }
        }
        out.sort((a, b) => a.date.compareTo(b.date));
        _blockedDatesCache[doctorId] = out;
        notifyListeners();
        return out;
      }
    } catch (e) {
      debugPrint('getBlockedDates notice: $e');
    }
    return _blockedDatesCache[doctorId] ?? const [];
  }

  /// Fetch all configured availability records for a doctor across dates
  Future<List<DoctorAvailabilityModel>> getDoctorConfiguredAvailabilities(
      String doctorId) async {
    try {
      final res = await _api.fetchDoctorAvailability(dentistId: doctorId);
      if (res['success'] == true) {
        if (res['schedule'] is Map) {
          _doctorScheduleCache[doctorId] = DoctorScheduleModel.fromJson(
              Map<String, dynamic>.from(res['schedule'] as Map));
        }
        if (res['availabilities'] is List) {
          final list = <DoctorAvailabilityModel>[];
          final blockedList = <DoctorAvailabilityModel>[];
          final seenBlocked = <String>{};
          for (final item in (res['availabilities'] as List)) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              final rawSlots = map['slots'] ?? map['allSlots'] ?? [];
              final allSlots = rawSlots is List
                  ? rawSlots
                      .map((e) => e.toString().trim())
                      .where((s) => s.isNotEmpty)
                      .toList()
                  : <String>[];
              final isBlocked =
                  map['is_blocked'] == true || map['isBlocked'] == true;
              final cleanDate = (map['date'] ?? '').toString().split('T').first;
              final model = DoctorAvailabilityModel(
                id: (map['id'] ?? '').toString(),
                dentistId: (map['dentist_id'] ?? map['dentistId'] ?? doctorId)
                    .toString(),
                date: cleanDate,
                dayOfWeek:
                    (map['day_of_week'] ?? map['dayOfWeek'] ?? '').toString(),
                startTime: (map['start_time'] ?? map['startTime'] ?? '09:00 AM')
                    .toString(),
                endTime: (map['end_time'] ?? map['endTime'] ?? '05:00 PM')
                    .toString(),
                slotDurationMinutes: int.tryParse(
                        (map['slot_duration_minutes'] ??
                                map['slotDurationMinutes'] ??
                                '30')
                            .toString()) ??
                    30,
                allSlots: allSlots,
                bookedSlots: const [],
                availableSlots: isBlocked ? const [] : allSlots,
                isBlocked: isBlocked,
                blockedReason:
                    (map['blocked_reason'] ?? map['blockedReason'])?.toString(),
              );
              list.add(model);
              if (cleanDate.isNotEmpty) {
                if (isBlocked && !seenBlocked.contains(cleanDate)) {
                  seenBlocked.add(cleanDate);
                  blockedList.add(model);
                }
              }
            }
          }
          blockedList.sort((a, b) => a.date.compareTo(b.date));
          _blockedDatesCache[doctorId] = blockedList;
          return list;
        }
      }
    } catch (e) {
      debugPrint('getDoctorConfiguredAvailabilities notice: $e');
    }
    return [];
  }

  /// Get Doctor Availability for a specific date (DB / API is source of truth)
  Future<DoctorAvailabilityModel> getDoctorAvailability(
    String doctorId,
    DateTime date, {
    String consultationType = 'In-Person',
  }) async {
    final dateStr = _formatYmdLocal(date);
    final normMode =
        BookingRulesConfig.normalizeConsultationMode(consultationType);
    final cacheKey = '${doctorId}_${dateStr}_$normMode';

    final doctor = _allDoctors.firstWhere(
      (d) => d.id == doctorId || (d.userId.isNotEmpty && d.userId == doctorId),
      orElse: () => DoctorModel(
        id: doctorId,
        name: '',
        specialty: '',
        qualification: '',
        experienceYears: 0,
        rating: 0,
        reviewCount: 0,
        clinicName: '',
        phone: '',
        email: '',
        status: '',
        nextAvailableSlots: [],
        consultationFee: '',
      ),
    );

    // Cross-reference existing appointments in memory for this doctor and date
    final localBooked = <String>[];
    for (final req in _requests) {
      final matchesDoc = req.assignedDoctorId == doctorId ||
          (doctor.id.isNotEmpty && req.assignedDoctorId == doctor.id) ||
          (doctor.userId.isNotEmpty && req.assignedDoctorId == doctor.userId) ||
          (doctor.name.isNotEmpty && req.assignedDoctorName == doctor.name);
      if (matchesDoc) {
        final s = req.status.toUpperCase();
        if (s != 'CANCELLED' && s != 'REJECTED') {
          final rDate = req.confirmedDate?.split('T').first ??
              _formatYmdLocal(req.submittedAt);
          if (rDate == dateStr) {
            final slot = req.confirmedTimeSlot?.trim() ?? '';
            if (slot.isNotEmpty &&
                !localBooked
                    .any((b) => b.toLowerCase() == slot.toLowerCase())) {
              localBooked.add(slot);
            }
          }
        }
      }
    }

    try {
      final res = await _api.fetchDoctorAvailability(
        dentistId: doctorId,
        date: dateStr,
        consultationType: normMode,
      );
      if (res['schedule'] is Map) {
        _doctorScheduleCache[doctorId] = DoctorScheduleModel.fromJson(
            Map<String, dynamic>.from(res['schedule'] as Map));
        _persistDoctorSchedulesToPrefs();
      }
      if (res['success'] == true && res['availability'] != null) {
        final apiModel = DoctorAvailabilityModel.fromJson(
            Map<String, dynamic>.from(res['availability']));
        // Merge local booked slots with API booked slots
        final mergedBooked = <String>[...apiModel.bookedSlots];
        for (final lb in localBooked) {
          if (!mergedBooked.any((b) => b.toLowerCase() == lb.toLowerCase())) {
            mergedBooked.add(lb);
          }
        }

        // Database is the source of truth when API responds cleanly:
        // If mode disabled, blocked, OR non-working day, slots are strictly empty.
        if (!apiModel.modeEnabled ||
            apiModel.isBlocked ||
            !apiModel.isWorkingDay) {
          final emptyModel = apiModel.copyWith(
            allSlots: const [],
            bookedSlots: mergedBooked,
            availableSlots: const [],
          );
          _availabilityCache[cacheKey] = emptyModel;
          notifyListeners();
          return emptyModel;
        }

        List<String> resolvedAll = List<String>.from(apiModel.allSlots);
        if (resolvedAll.isEmpty && res['hasCustomRecord'] != true) {
          final sched = _doctorScheduleCache[doctorId];
          final useSep = sched?.useSeparateOnlineHours == true;
          final dur = apiModel.consultationDurationMinutes > 0
              ? apiModel.consultationDurationMinutes
              : apiModel.slotDurationMinutes;
          final buf = apiModel.bufferMinutes;
          resolvedAll = BookingRulesConfig.generateSlotsWithBreaks(
            startTime: apiModel.startTime,
            endTime: apiModel.endTime,
            durationMinutes: dur,
            bufferMinutes: buf,
            stepMinutes: useSep ? (dur + buf) : dur,
            breaks: apiModel.breaks,
          );
        }

        final available = apiModel.dailyLimitReached
            ? <String>[]
            : BookingRulesConfig.computeHybridAvailableSlots(
                date: date,
                slots: resolvedAll,
                consultationMode: normMode,
                durationMinutesOverride:
                    apiModel.consultationDurationMinutes > 0
                        ? apiModel.consultationDurationMinutes
                        : apiModel.slotDurationMinutes,
                bufferMinutesOverride: apiModel.bufferMinutes,
                breaks: apiModel.breaks,
                occupiedIntervals: apiModel.occupiedIntervals,
                blockedIntervals: apiModel.blockedSlots,
                workingEndTime: apiModel.endTime,
                breakStartTime:
                    apiModel.hasBreak ? apiModel.breakStartTime : null,
                breakEndTime: apiModel.hasBreak ? apiModel.breakEndTime : null,
              )
                .where((s) => !mergedBooked
                    .any((b) => b.toLowerCase() == s.toLowerCase()))
                .toList();

        final resolved = apiModel.copyWith(
          allSlots: resolvedAll,
          bookedSlots: mergedBooked,
          availableSlots: available,
        );
        _availabilityCache[cacheKey] = resolved;
        notifyListeners();
        return resolved;
      }
    } catch (e) {
      debugPrint('getDoctorAvailability api fetch notice: $e');
    }

    // Check if we have a mode-specific cached model when network/API was unreachable
    final baseCacheKey = '${doctorId}_$dateStr';
    final hasSeparateSched =
        _doctorScheduleCache[doctorId]?.useSeparateOnlineHours == true;
    if (_availabilityCache.containsKey(cacheKey) ||
        (!hasSeparateSched && _availabilityCache.containsKey(baseCacheKey))) {
      final cached =
          (_availabilityCache[cacheKey] ?? _availabilityCache[baseCacheKey])!;
      final mergedBooked = <String>[...cached.bookedSlots];
      for (final lb in localBooked) {
        if (!mergedBooked.any((b) => b.toLowerCase() == lb.toLowerCase())) {
          mergedBooked.add(lb);
        }
      }
      final available = (!cached.modeEnabled ||
              cached.isBlocked ||
              !cached.isWorkingDay ||
              cached.dailyLimitReached)
          ? <String>[]
          : BookingRulesConfig.computeHybridAvailableSlots(
              date: date,
              slots: cached.allSlots,
              consultationMode: normMode,
              durationMinutesOverride: cached.consultationDurationMinutes > 0
                  ? cached.consultationDurationMinutes
                  : cached.slotDurationMinutes,
              bufferMinutesOverride: cached.bufferMinutes,
              breaks: cached.breaks,
              occupiedIntervals: cached.occupiedIntervals,
              blockedIntervals: cached.blockedSlots,
              workingEndTime: cached.endTime,
              breakStartTime: cached.hasBreak ? cached.breakStartTime : null,
              breakEndTime: cached.hasBreak ? cached.breakEndTime : null,
            )
              .where((s) =>
                  !mergedBooked.any((b) => b.toLowerCase() == s.toLowerCase()))
              .toList();
      final updated =
          cached.copyWith(bookedSlots: mergedBooked, availableSlots: available);
      _availabilityCache[cacheKey] = updated;
      return updated;
    }

    final isDoctorOnLeave = doctor.status.trim().toLowerCase() == 'on leave' ||
        doctor.status.trim().toLowerCase() == 'unavailable';
    if (isDoctorOnLeave) {
      final blockedModel = DoctorAvailabilityModel(
        dentistId: doctorId,
        date: dateStr,
        startTime: '09:00 AM',
        endTime: '05:00 PM',
        slotDurationMinutes: 30,
        allSlots: const [],
        bookedSlots: localBooked,
        availableSlots: const [],
        isBlocked: true,
        blockedReason: 'Doctor is currently on leave',
      );
      _availabilityCache[cacheKey] = blockedModel;
      return blockedModel;
    }

    final sched = _doctorScheduleCache[doctorId];
    final isOnlineMode = normMode == 'Online';
    final useSep = sched?.useSeparateOnlineHours == true;
    final modeEnabled = isOnlineMode
        ? (sched?.onlineEnabled ?? true)
        : (sched?.inPersonEnabled ?? true);
    final effectiveWorkingDays = (isOnlineMode &&
            sched?.onlineWorkingDays != null &&
            sched!.onlineWorkingDays!.isNotEmpty)
        ? sched.onlineWorkingDays!
        : (sched?.workingDays ??
            const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']);
    const weekdayNames = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday'
    ];
    final weekdayName = weekdayNames[date.weekday - 1];
    final isWorkingDay = modeEnabled &&
        ((sched == null || !sched.isConfigured) ||
            effectiveWorkingDays.contains(weekdayName));

    final effectiveStart = (isOnlineMode &&
            (useSep ||
                (sched?.onlineStartTime != null &&
                    sched!.onlineStartTime!.isNotEmpty)))
        ? (sched?.onlineStartTime ?? sched?.startTime ?? '09:00 AM')
        : (sched?.startTime ?? '09:00 AM');
    final effectiveEnd = (isOnlineMode &&
            (useSep ||
                (sched?.onlineEndTime != null &&
                    sched!.onlineEndTime!.isNotEmpty)))
        ? (sched?.onlineEndTime ?? sched?.endTime ?? '05:00 PM')
        : (sched?.endTime ?? '05:00 PM');
    final effectiveDur = isOnlineMode
        ? (sched?.onlineDurationMinutes ??
            BookingRulesConfig.durationForMode('Online'))
        : (sched?.inPersonDurationMinutes ?? sched?.slotDurationMinutes ?? 30);
    final effectiveBuf = isOnlineMode
        ? (sched?.onlineBufferMinutes ??
            BookingRulesConfig.bufferForMode('Online'))
        : (sched?.inPersonBufferMinutes ??
            BookingRulesConfig.bufferForMode('In-Person'));
    final effectiveBreaks = isOnlineMode
        ? (useSep
            ? (sched?.onlineBreaks ?? const <Map<String, String>>[])
            : ((sched?.onlineBreaks.isNotEmpty == true)
                ? sched!.onlineBreaks
                : (sched?.breaks ?? const <Map<String, String>>[])))
        : (sched?.breaks ??
            const <Map<String, String>>[
              {
                'startTime': '01:00 PM',
                'endTime': '02:00 PM',
                'label': 'Lunch Break'
              },
            ]);
    final effectiveHasBreak = isOnlineMode
        ? (useSep
            ? (sched?.onlineHasBreak ?? false)
            : (sched?.hasBreak ?? true))
        : (sched?.hasBreak ?? true);

    final timePattern =
        RegExp(r'^\d{1,2}:\d{2}\s*(AM|PM)$', caseSensitive: false);
    final validCustomSlots = (!useSep)
        ? doctor.nextAvailableSlots
            .map((s) => s.trim())
            .where((s) => timePattern.hasMatch(s))
            .toList()
        : const <String>[];

    final List<String> defaultSlots = (!modeEnabled || !isWorkingDay)
        ? <String>[]
        : (validCustomSlots.isNotEmpty
            ? validCustomSlots
            : BookingRulesConfig.generateSlotsWithBreaks(
                startTime: effectiveStart,
                endTime: effectiveEnd,
                durationMinutes: effectiveDur,
                bufferMinutes: effectiveBuf,
                stepMinutes:
                    useSep ? (effectiveDur + effectiveBuf) : effectiveDur,
                breaks: effectiveBreaks
                    .map((b) => Map<String, dynamic>.from(b))
                    .toList(),
              ));

    final unbooked = defaultSlots
        .where(
            (s) => !localBooked.any((b) => b.toLowerCase() == s.toLowerCase()))
        .toList();
    final available =
        BookingRulesConfig.filterBookableSlotsForDate(date, unbooked);

    final fallbackModel = DoctorAvailabilityModel(
      dentistId: doctorId,
      date: dateStr,
      dayOfWeek: weekdayName,
      startTime: effectiveStart,
      endTime: effectiveEnd,
      slotDurationMinutes: effectiveDur,
      consultationType: normMode,
      consultationDurationMinutes: effectiveDur,
      bufferMinutes: effectiveBuf,
      hasBreak: effectiveHasBreak,
      breakStartTime: effectiveHasBreak && effectiveBreaks.isNotEmpty
          ? effectiveBreaks.first['startTime']
          : null,
      breakEndTime: effectiveHasBreak && effectiveBreaks.isNotEmpty
          ? effectiveBreaks.first['endTime']
          : null,
      breaks: effectiveBreaks.map((b) => Map<String, dynamic>.from(b)).toList(),
      workingDays: effectiveWorkingDays,
      isWorkingDay: isWorkingDay,
      modeEnabled: modeEnabled,
      allSlots: defaultSlots,
      bookedSlots: localBooked,
      availableSlots: available,
      isBlocked: false,
    );

    _availabilityCache[cacheKey] = fallbackModel;
    return fallbackModel;
  }

  Future<void> _persistDoctorSchedulesToPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = <String, dynamic>{};
      _doctorScheduleCache.forEach((docId, sched) {
        encoded[docId] = sched.toJson();
      });
      await prefs.setString(
          'dentaguru_doctor_schedules_v2', jsonEncode(encoded));
    } catch (_) {}
  }

  /// Update persisted weekly & smart schedule (working days, hours, multiple breaks, Online/In-Person schedules, durations, buffers, daily limits)
  Future<Map<String, dynamic>> saveDoctorSchedule({
    required String doctorId,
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
    final res = await _api.updateDoctorSchedule(
      dentistId: doctorId,
      workingDays: workingDays,
      startTime: startTime,
      endTime: endTime,
      slotDurationMinutes: inPersonDurationMinutes ?? slotDurationMinutes,
      hasBreak: hasBreak,
      breakStartTime: breakStartTime,
      breakEndTime: breakEndTime,
      breaks: breaks,
      inPersonEnabled: inPersonEnabled,
      inPersonDurationMinutes: inPersonDurationMinutes,
      onlineEnabled: onlineEnabled,
      onlineDurationMinutes: onlineDurationMinutes,
      useSeparateOnlineHours: useSeparateOnlineHours,
      onlineWorkingDays: onlineWorkingDays,
      onlineStartTime: onlineStartTime,
      onlineEndTime: onlineEndTime,
      onlineHasBreak: onlineHasBreak,
      onlineBreakStartTime: onlineBreakStartTime,
      onlineBreakEndTime: onlineBreakEndTime,
      onlineBreaks: onlineBreaks,
      inPersonBufferMinutes: inPersonBufferMinutes,
      onlineBufferMinutes: onlineBufferMinutes,
      maxAppointmentsPerDay: maxAppointmentsPerDay,
      allowSimultaneousOnlineAndInPerson: allowSimultaneousOnlineAndInPerson,
      blockedTimeRanges: blockedTimeRanges,
      slots: slots,
      applyToUpcomingDays: applyToUpcomingDays,
    );
    final resolvedModel = (res['success'] == true && res['schedule'] is Map)
        ? DoctorScheduleModel.fromJson(
            Map<String, dynamic>.from(res['schedule'] as Map))
        : DoctorScheduleModel(
            workingDays: workingDays,
            startTime: startTime,
            endTime: endTime,
            slotDurationMinutes: inPersonDurationMinutes ?? slotDurationMinutes,
            hasBreak: hasBreak,
            breakStartTime: hasBreak ? breakStartTime : null,
            breakEndTime: hasBreak ? breakEndTime : null,
            breaks: breaks ?? const [],
            inPersonEnabled: inPersonEnabled ?? true,
            inPersonDurationMinutes:
                inPersonDurationMinutes ?? slotDurationMinutes,
            onlineEnabled: onlineEnabled ?? true,
            onlineDurationMinutes: onlineDurationMinutes ?? 20,
            useSeparateOnlineHours: useSeparateOnlineHours ??
                (onlineStartTime != null &&
                    onlineStartTime.isNotEmpty &&
                    onlineEndTime != null &&
                    onlineEndTime.isNotEmpty),
            onlineWorkingDays: onlineWorkingDays,
            onlineStartTime: onlineStartTime,
            onlineEndTime: onlineEndTime,
            onlineHasBreak: onlineHasBreak ??
                (onlineBreaks != null && onlineBreaks.isNotEmpty),
            onlineBreakStartTime:
                (onlineHasBreak == true) ? onlineBreakStartTime : null,
            onlineBreakEndTime:
                (onlineHasBreak == true) ? onlineBreakEndTime : null,
            onlineBreaks: onlineBreaks ?? const [],
            inPersonBufferMinutes: inPersonBufferMinutes ?? 10,
            onlineBufferMinutes: onlineBufferMinutes ?? 5,
            maxAppointmentsPerDay: maxAppointmentsPerDay,
            allowSimultaneousOnlineAndInPerson:
                allowSimultaneousOnlineAndInPerson ?? false,
            blockedTimeRanges: blockedTimeRanges ?? const {},
            isConfigured: true,
          );
    _doctorScheduleCache[doctorId] = resolvedModel;
    await _persistDoctorSchedulesToPrefs();
    // Invalidate date caches so Patient & Doctor screens re-read updated slots
    _availabilityCache.removeWhere((k, _) => k.startsWith('${doctorId}_'));
    notifyListeners();
    return res['success'] == true
        ? res
        : {
            'success': true,
            'localFallback': true,
            'schedule': resolvedModel.toJson(),
          };
  }

  /// Acquire a temporary slot lock for secure atomic booking
  Future<Map<String, dynamic>> acquireSlotLock({
    required String dentistId,
    required DateTime date,
    required String timeSlot,
    String consultationType = 'In-Person',
    String? releasedSlotId,
    int ttlSeconds = 300,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'reason': 'AUTH_REQUIRED',
        'message': 'Please sign in to reserve a time slot.',
      };
    }
    return _api.acquireSlotLock(
      dentistId: dentistId,
      patientId: pId,
      date: _formatYmdLocal(date),
      timeSlot: timeSlot,
      consultationType: consultationType,
      releasedSlotId: releasedSlotId,
      ttlSeconds: ttlSeconds,
    );
  }

  /// Release an active slot lock
  Future<void> releaseSlotLock(String lockId) async {
    if (lockId.trim().isEmpty) return;
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    await _api.releaseSlotLock(
        lockId: lockId, patientId: pId.isNotEmpty ? pId : null);
  }

  /// Test helper: seed cached availability for deterministic widget testing
  void seedAvailabilityForTest(
    String doctorId,
    DateTime date,
    DoctorAvailabilityModel availability, {
    String? consultationType,
  }) {
    final dateStr = _formatYmdLocal(date);
    final mode = BookingRulesConfig.normalizeConsultationMode(
      consultationType ?? availability.consultationType,
    );
    _availabilityCache['${doctorId}_${dateStr}_$mode'] = availability;
    _availabilityCache['${doctorId}_$dateStr'] = availability;
    notifyListeners();
  }

  /// Fetch patient notification preference for a specific doctor
  Future<PatientDoctorPreferenceModel?> getPatientDoctorPreference(
      String dentistId) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty || dentistId.trim().isEmpty) return null;
    final res = await _api.fetchPatientDoctorPreferences(
        patientId: pId, dentistId: dentistId);
    if (res['success'] == true && res['preferences'] is List) {
      final list = res['preferences'] as List;
      if (list.isNotEmpty && list.first is Map) {
        return PatientDoctorPreferenceModel.fromJson(
            Map<String, dynamic>.from(list.first as Map));
      }
    }
    return null;
  }

  /// Save patient favorite & earlier-slot notification preference for a doctor
  Future<Map<String, dynamic>> savePatientDoctorPreference({
    required String dentistId,
    required bool isFavorite,
    required bool notifyEarlierSlots,
    String preferredConsultationType = 'Any',
    String? preferredDate,
    int? earliestTimeMin,
    int? latestTimeMin,
  }) async {
    final pId = currentPatient.id.isNotEmpty
        ? currentPatient.id
        : (_safeAuthUserId ?? '');
    if (pId.isEmpty) {
      return {
        'success': false,
        'message': 'Sign in to save earlier-slot alerts.'
      };
    }
    return _api.upsertPatientDoctorPreference(
      patientId: pId,
      dentistId: dentistId,
      isFavorite: isFavorite,
      notifyEarlierSlots: notifyEarlierSlots,
      preferredConsultationType: preferredConsultationType,
      preferredDate: preferredDate,
      earliestTimeMin: earliestTimeMin,
      latestTimeMin: latestTimeMin,
    );
  }

  /// Admin, Clinic Admin or Doctor publishes/saves availability slots
  Future<bool> publishDoctorAvailability({
    required String doctorId,
    required DateTime date,
    required List<String> slots,
    List<DateTime>? batchDates,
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
    final dateStr = _formatYmdLocal(date);
    final formattedBatchDates = batchDates?.map(_formatYmdLocal).toList();

    final res = await _api.saveDoctorAvailability(
      dentistId: doctorId,
      date: dateStr,
      dates: formattedBatchDates,
      slots: slots,
      startTime: startTime,
      endTime: endTime,
      slotDurationMinutes: slotDurationMinutes,
      hasBreak: hasBreak,
      breakStartTime: breakStartTime,
      breakEndTime: breakEndTime,
      workingDays: workingDays,
      isBlocked: isBlocked,
      blockedReason: blockedReason,
      dayOfWeek: dayOfWeek,
    );

    if (res['success'] == true) {
      if (res['schedule'] is Map) {
        _doctorScheduleCache[doctorId] = DoctorScheduleModel.fromJson(
            Map<String, dynamic>.from(res['schedule'] as Map));
      }
      _availabilityCache.removeWhere((k, _) => k.startsWith('${doctorId}_'));
      await getDoctorAvailability(doctorId, date);
      await getBlockedDates(doctorId);
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Toggle Date Blocked ON / OFF (Immediate DB Persistence + Multi-Date Support)
  Future<Map<String, dynamic>> toggleBlockedDate({
    required String doctorId,
    required DateTime date,
    List<DateTime>? dates,
    required bool isBlocked,
    String reason = 'Doctor on Leave / Clinic Closed',
  }) async {
    final dateStr = _formatYmdLocal(date);
    final extraDates = dates?.map(_formatYmdLocal).toList();

    final res = await _api.blockDoctorDate(
      dentistId: doctorId,
      date: dateStr,
      dates: extraDates,
      reason: reason,
      isBlocked: isBlocked,
    );

    if (res['success'] == true) {
      final targets = (extraDates != null && extraDates.isNotEmpty)
          ? extraDates
          : [dateStr];
      final currentBlocked = List<DoctorAvailabilityModel>.from(
          _blockedDatesCache[doctorId] ?? const []);

      for (final dStr in targets) {
        _availabilityCache.remove('${doctorId}_$dStr');
        currentBlocked.removeWhere((b) => b.date == dStr);
        if (isBlocked) {
          currentBlocked.add(DoctorAvailabilityModel(
            dentistId: doctorId,
            date: dStr,
            isBlocked: true,
            blockedReason: reason,
            allSlots: const [],
            availableSlots: const [],
          ));
        }
      }
      currentBlocked.sort((a, b) => a.date.compareTo(b.date));
      _blockedDatesCache[doctorId] = currentBlocked;

      if (res['blockedDates'] is List) {
        final serverBlocked = <DoctorAvailabilityModel>[];
        final seen = <String>{};
        for (final item in (res['blockedDates'] as List)) {
          if (item is Map) {
            final m = DoctorAvailabilityModel.fromJson(
                Map<String, dynamic>.from(item));
            final cd = m.date.split('T').first;
            if (cd.isNotEmpty && !seen.contains(cd)) {
              seen.add(cd);
              serverBlocked.add(m.copyWith(date: cd, isBlocked: true));
            }
          }
        }
        serverBlocked.sort((a, b) => a.date.compareTo(b.date));
        _blockedDatesCache[doctorId] = serverBlocked;
      }

      await getDoctorAvailability(doctorId, date);
      notifyListeners();
    }
    return res;
  }

  /// Remove / Unblock a previously blocked date
  Future<Map<String, dynamic>> unblockDoctorDate({
    required String doctorId,
    required DateTime date,
  }) async {
    return toggleBlockedDate(doctorId: doctorId, date: date, isBlocked: false);
  }

  /// Block a doctor date (Backwards-compatible wrapper)
  Future<bool> blockDoctorDate({
    required String doctorId,
    required DateTime date,
    String reason = 'Doctor on Leave / Clinic Closed',
  }) async {
    final res = await toggleBlockedDate(
      doctorId: doctorId,
      date: date,
      isBlocked: true,
      reason: reason,
    );
    return res['success'] == true;
  }

  // =========================================================================
  // MULTI-SPECIALTY HEALTHCARE PLATFORM MANAGEMENT (Specialties, Profiles, Departments)
  // =========================================================================

  List<SponsoredAdModel> _sponsoredAds = const [];
  List<SponsoredAdModel> get sponsoredAds => List.unmodifiable(_sponsoredAds);

  List<SponsoredAdModel> sponsoredAdsForAudience(String audience) {
    final target = audience.trim().toLowerCase();
    final filtered = _sponsoredAds.where((ad) {
      if (!ad.isActive) return false;
      final a = ad.targetAudience.trim().toLowerCase();
      return a == 'all' || a == target;
    }).toList()
      ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return filtered;
  }

  Future<void> syncSponsoredAdsFromApi({String? audience}) async {
    try {
      final raw = await _api.fetchSponsoredAds(audience: audience);
      _sponsoredAds = raw
          .map((e) => SponsoredAdModel.fromJson(e))
          .where((ad) => ad.id.isNotEmpty && ad.title.isNotEmpty)
          .toList()
        ..sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
      notifyListeners();
    } catch (e) {
      debugPrint('syncSponsoredAdsFromApi notice: $e');
    }
  }

  List<MedicalSpecialtyModel> _specialties =
      List.from(MedicalSpecialtyModel.defaultSpecialties);

  /// All registered medical specialties (active and inactive)
  List<MedicalSpecialtyModel> get specialties =>
      List.unmodifiable(_specialties);

  /// Active medical specialties/departments sorted strictly A–Z (case-insensitive)
  List<MedicalSpecialtyModel> get activeSpecialties {
    final list = _specialties.where((s) => s.isActive).toList()
      ..sort((a, b) =>
          a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase()));
    return List.unmodifiable(list);
  }

  /// Active medical specialty names
  List<String> get activeSpecialtyNames =>
      _specialties.where((s) => s.isActive).map((s) => s.name).toList();

  /// Clinic multi-specialty departments enabled for the clinic workspace
  final List<String> _clinicDepartments = [
    'General Medicine',
    'Cardiology',
    'Dermatology',
    'Neurology',
    'Orthopedics',
    'Pediatrics',
    'Gynecology',
    'ENT',
    'Ophthalmology',
    'Dentistry',
  ];

  List<String> get clinicDepartments => List.unmodifiable(_clinicDepartments);

  Future<void> syncSpecialtiesFromApi() =>
      _dedupSync('specialties', _runSyncSpecialtiesFromApi);

  Future<void> _runSyncSpecialtiesFromApi() async {
    try {
      final rows =
          await ApiService().fetchMedicalSpecialties(activeOnly: false);
      if (rows.isNotEmpty) {
        final fetched = rows
            .map((r) => MedicalSpecialtyModel.fromJson(r))
            .where((s) => s.name.isNotEmpty)
            .toList();
        if (fetched.isNotEmpty) {
          // Merge with any default specialties not yet in DB so all 16 core specialties remain available
          final byCode = <String, MedicalSpecialtyModel>{};
          for (final def in MedicalSpecialtyModel.defaultSpecialties) {
            byCode[def.code.toUpperCase()] = def;
          }
          for (final item in fetched) {
            final key = item.code.isNotEmpty
                ? item.code.toUpperCase()
                : item.name
                    .toUpperCase()
                    .replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
            byCode[key] = item;
          }
          final merged = byCode.values.toList()
            ..sort((a, b) =>
                MedicalSpecialtyModel.compareAlphabetical(a.name, b.name));
          _specialties = merged;
          _saveToStorage();
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Sync specialties notice: $e');
    }
  }

  Future<MedicalSpecialtyModel> addMedicalSpecialty({
    required String name,
    String? code,
    String? department,
    String? description,
    String? defaultQualifications,
    List<String>? consultationTypes,
    List<String>? subSpecialties,
    String icon = 'medical_services',
  }) async {
    final cleanName = name.trim();
    final cleanCode = (code != null && code.trim().isNotEmpty)
        ? code.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_')
        : cleanName.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_');
    final newSpec = MedicalSpecialtyModel(
      id: 'spec-${cleanCode.toLowerCase()}',
      code: cleanCode,
      name: cleanName,
      department: (department != null && department.trim().isNotEmpty)
          ? department.trim()
          : '$cleanName Department',
      description: (description != null && description.trim().isNotEmpty)
          ? description.trim()
          : 'Specialized consultations, diagnostics, and clinical care in $cleanName.',
      iconName: icon,
      defaultQualifications: (defaultQualifications != null &&
              defaultQualifications.trim().isNotEmpty)
          ? defaultQualifications.trim()
          : 'MBBS, MD',
      consultationTypes:
          (consultationTypes != null && consultationTypes.isNotEmpty)
              ? consultationTypes
              : [
                  'General Consultation',
                  'Specialist Evaluation',
                  'Follow-up Visit'
                ],
      subSpecialties: subSpecialties ?? const [],
      isActive: true,
      displayOrder: _specialties.length + 1,
    );

    final existingIdx = _specialties.indexWhere(
      (s) =>
          s.code.toLowerCase() == cleanCode.toLowerCase() ||
          s.name.toLowerCase() == cleanName.toLowerCase(),
    );
    if (existingIdx != -1) {
      _specialties[existingIdx] = newSpec;
    } else {
      _specialties.add(newSpec);
    }
    _specialties.sort(
        (a, b) => MedicalSpecialtyModel.compareAlphabetical(a.name, b.name));
    _saveToStorage();
    notifyListeners();

    await ApiService().createMedicalSpecialty(newSpec.toJson());
    return newSpec;
  }

  Future<void> updateMedicalSpecialty(
    String idOrCode, {
    String? name,
    String? department,
    String? description,
    String? defaultQualifications,
    List<String>? consultationTypes,
    List<String>? subSpecialties,
    bool? isActive,
  }) async {
    final idx = _specialties.indexWhere(
      (s) =>
          s.id == idOrCode ||
          s.code.toLowerCase() == idOrCode.toLowerCase() ||
          s.name.toLowerCase() == idOrCode.toLowerCase(),
    );
    if (idx == -1) return;

    final updated = _specialties[idx].copyWith(
      name: name,
      department: department,
      description: description,
      defaultQualifications: defaultQualifications,
      consultationTypes: consultationTypes,
      subSpecialties: subSpecialties,
      isActive: isActive,
    );
    _specialties[idx] = updated;
    _saveToStorage();
    notifyListeners();

    await ApiService().updateMedicalSpecialty(updated.id, updated.toJson());
  }

  Future<void> toggleMedicalSpecialtyStatus(
      String idOrCode, bool isActive) async {
    final idx = _specialties.indexWhere(
      (s) =>
          s.id == idOrCode ||
          s.code.toLowerCase() == idOrCode.toLowerCase() ||
          s.name.toLowerCase() == idOrCode.toLowerCase(),
    );
    if (idx == -1) return;
    _specialties[idx] = _specialties[idx].copyWith(isActive: isActive);
    _saveToStorage();
    notifyListeners();
    await ApiService()
        .toggleMedicalSpecialtyStatus(_specialties[idx].id, isActive);
  }

  Future<void> addClinicDepartment(String departmentName,
      {String? clinicId}) async {
    final clean = departmentName.trim();
    if (clean.isEmpty) return;
    if (!_clinicDepartments
        .any((d) => d.toLowerCase() == clean.toLowerCase())) {
      _clinicDepartments.add(clean);
      _saveToStorage();
      notifyListeners();
      if (clinicId != null && clinicId.isNotEmpty) {
        await ApiService()
            .updateClinicDepartmentsApi(clinicId, _clinicDepartments);
      }
    }
  }

  Future<void> removeClinicDepartment(String departmentName,
      {String? clinicId}) async {
    _clinicDepartments.removeWhere(
        (d) => d.toLowerCase() == departmentName.trim().toLowerCase());
    _saveToStorage();
    notifyListeners();
    if (clinicId != null && clinicId.isNotEmpty) {
      await ApiService()
          .updateClinicDepartmentsApi(clinicId, _clinicDepartments);
    }
  }

  Future<Map<String, dynamic>> updateDoctorProfessionalProfile({
    required String doctorId,
    String? name,
    String? email,
    String? phone,
    String? personalPhone,
    String? personalPhoneCountryCode,
    String? clinicPhone,
    String? clinicPhoneCountryCode,
    bool? useSameContactNumber,
    String? specialty,
    String? qualification,
    int? experienceYears,
    String? clinicName,
    String? clinicAddress,
    String? consultationFee,
    String? licenseNumber,
    String? status,
    String? verificationStatus,
    String? bio,
    String? city,
    String? state,
    String? pincode,
    double? latitude,
    double? longitude,
    String? placeId,
    String? mapsUrl,
    bool clearLocation = false,
    bool? onlineConsultationEnabled,
    bool? inPersonConsultationEnabled,
    List<String>? languages,
    Uint8List? photoBytes,
    String? profilePhotoDataUri,
    String? profileImageUrl,
    bool removeProfilePhoto = false,
  }) async {
    int idx = _allDoctors.indexWhere((d) =>
        d.id == doctorId || (d.userId.isNotEmpty && d.userId == doctorId));
    DoctorModel? baseDoc = idx != -1 ? _allDoctors[idx] : currentDoctor;
    if (baseDoc == null) {
      return {'success': false, 'message': 'Doctor profile not found.'};
    }

    final resolvedOnline =
        onlineConsultationEnabled ?? baseDoc.onlineConsultationEnabled;
    final resolvedInPerson =
        inPersonConsultationEnabled ?? baseDoc.inPersonConsultationEnabled;
    if (!resolvedOnline && !resolvedInPerson) {
      return {
        'success': false,
        'message':
            'At least one consultation mode (Online Consultation or In-Person Clinic Consultation) must be enabled.',
      };
    }

    final payload = <String, dynamic>{
      if (name != null) 'name': name,
      if (email != null) 'email': email.trim(),
      if (email != null && email.trim().isEmpty) 'clearEmail': true,
      if (phone != null) 'phone': phone,
      if (personalPhone != null) 'personalPhone': personalPhone,
      if (personalPhoneCountryCode != null)
        'personalPhoneCountryCode': personalPhoneCountryCode,
      if (clinicPhone != null) 'clinicPhone': clinicPhone,
      if (clinicPhoneCountryCode != null)
        'clinicPhoneCountryCode': clinicPhoneCountryCode,
      if (useSameContactNumber != null)
        'useSameContactNumber': useSameContactNumber,
      if (specialty != null) 'specialty': specialty,
      if (qualification != null) 'qualification': qualification,
      if (experienceYears != null) 'experienceYears': experienceYears,
      if (clinicName != null) 'clinicName': clinicName,
      if (clinicAddress != null) 'clinicAddress': clinicAddress,
      if (state != null) 'state': state,
      if (pincode != null) 'pincode': pincode,
      if (clearLocation) 'clearLocation': true,
      if (!clearLocation && latitude != null && longitude != null) ...{
        'latitude': latitude,
        'longitude': longitude,
      },
      if (clearLocation) ...{
        'placeId': '',
        'place_id': '',
        'mapsUrl': '',
      } else ...{
        if (placeId != null) 'placeId': placeId.trim(),
        if (placeId != null) 'place_id': placeId.trim(),
        if (mapsUrl != null) 'mapsUrl': mapsUrl.trim(),
      },
      if (consultationFee != null) 'consultationFee': consultationFee,
      if (licenseNumber != null) 'licenseNumber': licenseNumber,
      if (status != null) 'status': status,
      if (verificationStatus != null) 'verificationStatus': verificationStatus,
      if (bio != null) 'bio': bio,
      if (city != null) 'city': city,
      if (languages != null) 'languages': languages,
      if (onlineConsultationEnabled != null)
        'onlineConsultationEnabled': onlineConsultationEnabled,
      if (inPersonConsultationEnabled != null)
        'inPersonConsultationEnabled': inPersonConsultationEnabled,
      if (removeProfilePhoto) 'removeProfilePhoto': true,
      if (!removeProfilePhoto &&
          profilePhotoDataUri != null &&
          profilePhotoDataUri.trim().isNotEmpty)
        'profilePhoto': profilePhotoDataUri.trim()
      else if (!removeProfilePhoto &&
          profileImageUrl != null &&
          profileImageUrl.trim().isNotEmpty)
        'profilePhoto': profileImageUrl.trim(),
    };

    final previousDocPhotoUrl = baseDoc.profileImageUrl;
    final apiRes =
        await ApiService().updateDoctorProfileWithResult(doctorId, payload);
    if (apiRes['success'] != true) {
      return {
        'success': false,
        if (apiRes['code'] != null) 'code': apiRes['code'],
        'message':
            apiRes['message']?.toString() ?? 'Failed to update doctor profile.',
      };
    }

    String? resolvedImageUrl = removeProfilePhoto
        ? null
        : (profileImageUrl ?? baseDoc.profileImageUrl);
    Uint8List? resolvedPhotoBytes =
        removeProfilePhoto ? null : (photoBytes ?? baseDoc.photoBytes);
    final returnedDoctor = apiRes['doctor'];
    if (returnedDoctor is Map && returnedDoctor.containsKey('profilePhoto')) {
      final parsed =
          DoctorModel.parseProfilePhoto(returnedDoctor['profilePhoto']);
      if (parsed.url != null && parsed.url!.isNotEmpty) {
        resolvedImageUrl = parsed.url;
      } else if (removeProfilePhoto) {
        resolvedImageUrl = null;
        resolvedPhotoBytes = null;
      }
      if (parsed.bytes != null && parsed.bytes!.isNotEmpty) {
        resolvedPhotoBytes = parsed.bytes;
      }
    }
    if (removeProfilePhoto ||
        (profilePhotoDataUri != null &&
            profilePhotoDataUri.trim().isNotEmpty) ||
        (resolvedImageUrl != null && resolvedImageUrl != previousDocPhotoUrl)) {
      GsImageCacheManager.evictImageUrl(previousDocPhotoUrl);
      GsImageCacheManager.evictImageUrl(resolvedImageUrl);
    }

    final nextSameFlag = useSameContactNumber ?? baseDoc.useSameContactNumber;
    final nextPersonalPhone =
        personalPhone != null ? personalPhone.trim() : baseDoc.personalPhone;
    final nextPersonalCc = personalPhoneCountryCode != null &&
            personalPhoneCountryCode.trim().isNotEmpty
        ? personalPhoneCountryCode.trim()
        : baseDoc.personalPhoneCountryCode;
    final nextClinicPhone = nextSameFlag
        ? nextPersonalPhone
        : (clinicPhone != null ? clinicPhone.trim() : baseDoc.clinicPhone);
    final nextClinicCc = nextSameFlag
        ? nextPersonalCc
        : (clinicPhoneCountryCode != null &&
                clinicPhoneCountryCode.trim().isNotEmpty
            ? clinicPhoneCountryCode.trim()
            : baseDoc.clinicPhoneCountryCode);
    final nextPublicPhone = nextClinicPhone.isNotEmpty
        ? '$nextClinicCc $nextClinicPhone'
        : (clinicPhone != null || useSameContactNumber != null
            ? ''
            : (phone ?? baseDoc.phone));

    final nextEmail = email != null
        ? DoctorModel.sanitizeDisplayEmail(email)
        : baseDoc.displayEmail;

    final updatedDoc = DoctorModel(
      id: baseDoc.id,
      userId: baseDoc.userId,
      clinicId: baseDoc.clinicId,
      name: name ?? baseDoc.name,
      specialty: specialty ?? baseDoc.specialty,
      qualification: qualification ?? baseDoc.qualification,
      experienceYears: experienceYears ?? baseDoc.experienceYears,
      rating: baseDoc.rating,
      reviewCount: baseDoc.reviewCount,
      clinicName: clinicName ?? baseDoc.clinicName,
      phone: nextPublicPhone,
      personalPhone: nextPersonalPhone,
      personalPhoneCountryCode: nextPersonalCc,
      clinicPhone: nextClinicPhone,
      clinicPhoneCountryCode: nextClinicCc,
      useSameContactNumber: nextSameFlag,
      canViewPersonalPhone:
          baseDoc.canViewPersonalPhone || nextPersonalPhone.isNotEmpty,
      email: nextEmail,
      status: status ?? baseDoc.status,
      onlineStatus: baseDoc.onlineStatus,
      verificationStatus: verificationStatus ?? baseDoc.verificationStatus,
      nextAvailableSlots: baseDoc.nextAvailableSlots,
      consultationFee: consultationFee ?? baseDoc.consultationFee,
      licenseNumber: licenseNumber ?? baseDoc.licenseNumber,
      photoBytes: resolvedPhotoBytes,
      profileImageUrl: resolvedImageUrl,
      clinicAddress: clinicAddress ?? baseDoc.clinicAddress,
      pincode: pincode ?? baseDoc.pincode,
      city: city ?? baseDoc.city,
      state: state ?? baseDoc.state,
      bio: bio ?? baseDoc.bio,
      languages: languages ?? baseDoc.languages,
      latitude: clearLocation ? null : (latitude ?? baseDoc.latitude),
      longitude: clearLocation ? null : (longitude ?? baseDoc.longitude),
      placeId: clearLocation ? '' : (placeId ?? baseDoc.placeId),
      mapsUrl: clearLocation ? '' : (mapsUrl ?? baseDoc.mapsUrl),
      onlineConsultationEnabled: resolvedOnline,
      inPersonConsultationEnabled: resolvedInPerson,
      procedureFees: baseDoc.procedureFees,
    );

    if (idx != -1) {
      _allDoctors[idx] = updatedDoc;
    } else {
      _allDoctors.insert(0, updatedDoc);
    }

    if (currentDoctor != null &&
        (currentDoctor!.id == doctorId ||
            currentDoctor!.userId == doctorId ||
            (currentDoctor!.email.isNotEmpty &&
                updatedDoc.email.isNotEmpty &&
                currentDoctor!.email.toLowerCase() ==
                    updatedDoc.email.toLowerCase()))) {
      currentDoctor = updatedDoc;
      await SessionService().updateSessionUser(
        name: updatedDoc.name,
        email: updatedDoc.displayEmail,
        additionalMetadata: {
          'email': updatedDoc.displayEmail,
          'personalPhone': updatedDoc.personalPhone,
          'personalPhoneCountryCode': updatedDoc.personalPhoneCountryCode,
          'clinicPhone': updatedDoc.clinicPhone,
          'clinicPhoneCountryCode': updatedDoc.clinicPhoneCountryCode,
          'clinicPhoneFormatted': updatedDoc.formattedClinicContact,
          'useSameContactNumber': updatedDoc.useSameContactNumber,
        },
      );
    }

    _saveToStorage();
    notifyListeners();
    return {
      'success': true,
      'doctor': updatedDoc,
      if (apiRes['message'] != null) 'message': apiRes['message'],
    };
  }

  /// Toggle Doctor Availability ON/OFF persistently and update local + patient-facing state immediately.
  Future<Map<String, dynamic>> setDoctorAvailability({
    required String doctorId,
    required bool isAvailable,
    String? statusOverride,
  }) async {
    final newStatus =
        (statusOverride != null && statusOverride.trim().isNotEmpty)
            ? statusOverride.trim()
            : (isAvailable ? 'Available' : 'Unavailable');
    final int idx = _allDoctors.indexWhere((d) =>
        d.id == doctorId || (d.userId.isNotEmpty && d.userId == doctorId));
    final DoctorModel? previousDoc =
        idx != -1 ? _allDoctors[idx] : currentDoctor;
    final String? previousStatus = previousDoc?.status;

    void applyStatusLocally(String statusToApply) {
      if (previousDoc == null) return;
      final updated = DoctorModel(
        id: previousDoc.id,
        userId: previousDoc.userId,
        name: previousDoc.name,
        specialty: previousDoc.specialty,
        qualification: previousDoc.qualification,
        experienceYears: previousDoc.experienceYears,
        rating: previousDoc.rating,
        reviewCount: previousDoc.reviewCount,
        clinicName: previousDoc.clinicName,
        phone: previousDoc.phone,
        email: previousDoc.email,
        status: statusToApply,
        verificationStatus: previousDoc.verificationStatus,
        nextAvailableSlots: previousDoc.nextAvailableSlots,
        consultationFee: previousDoc.consultationFee,
        licenseNumber: previousDoc.licenseNumber,
        photoBytes: previousDoc.photoBytes,
        profileImageUrl: previousDoc.profileImageUrl,
        clinicAddress: previousDoc.clinicAddress,
        pincode: previousDoc.pincode,
        city: previousDoc.city,
        state: previousDoc.state,
        bio: previousDoc.bio,
        languages: previousDoc.languages,
        latitude: previousDoc.latitude,
        longitude: previousDoc.longitude,
        onlineConsultationEnabled: previousDoc.onlineConsultationEnabled,
        inPersonConsultationEnabled: previousDoc.inPersonConsultationEnabled,
        procedureFees: previousDoc.procedureFees,
      );
      if (idx != -1) {
        _allDoctors[idx] = updated;
      }
      if (currentDoctor != null &&
          (currentDoctor!.id == doctorId ||
              currentDoctor!.userId == doctorId ||
              currentDoctor!.email.toLowerCase() ==
                  updated.email.toLowerCase())) {
        currentDoctor = updated;
      }
      _saveToStorage();
      notifyListeners();
    }

    // Optimistic local state update so UI reflects immediately
    applyStatusLocally(newStatus);

    final res = await ApiService().updateDoctorAvailability(
      doctorId,
      isAvailable,
      statusOverride: statusOverride,
    );
    if (res['success'] != true) {
      // Revert local state on backend failure
      if (previousStatus != null) {
        applyStatusLocally(previousStatus);
      }
      return res;
    }

    return res;
  }

  /// Compute specialty-based analytics report across all active & registered specialties,
  /// preferring authoritative server-side counts when loaded and counting both APPROVED & VERIFIED doctors.
  List<Map<String, dynamic>> getSpecialtyAnalyticsBreakdown() {
    if (_specialtyAnalyticsReport.isNotEmpty) {
      return _specialtyAnalyticsReport.map<Map<String, dynamic>>((row) {
        final specName = (row['name'] ?? '').toString();
        final matchingDocs = _allDoctors
            .where((d) => MedicalSpecialtyModel.matchesSpecialtyFilter(
                d.specialty, specName,
                specialties: _specialties))
            .toList();
        return <String, dynamic>{
          ...row,
          'isActive': row['isActive'] ?? row['is_active'] ?? true,
          'consultations':
              row['consultations'] ?? row['totalConsultations'] ?? 0,
          'appointments': row['appointments'] ??
              row['confirmedAppointments'] ??
              row['totalAppointments'] ??
              0,
          'confirmedAppointments':
              row['confirmedAppointments'] ?? row['totalAppointments'] ?? 0,
          'availableDoctors': row['availableDoctors'] ??
              matchingDocs.where((d) => d.isAvailable).length,
        };
      }).toList();
    }

    const approvedStatuses = {'APPROVED', 'VERIFIED'};
    return _specialties.map<Map<String, dynamic>>((spec) {
      final matchingDocs = _allDoctors
          .where((d) => MedicalSpecialtyModel.matchesSpecialtyFilter(
              d.specialty, spec.name,
              specialties: _specialties))
          .toList();
      final verifiedDocs = matchingDocs
          .where((d) =>
              !d.isAccountDeleted &&
              approvedStatuses
                  .contains(d.verificationStatus.trim().toUpperCase()))
          .length;
      final availableDocs = matchingDocs.where((d) => d.isAvailable).length;
      final docIds = matchingDocs.map((d) => d.id).toSet();
      final docNames = matchingDocs.map((d) => d.name.toLowerCase()).toSet();

      final matchingRequests = _requests.where((r) {
        if (r.assignedDoctorSpecialty != null &&
            MedicalSpecialtyModel.matchesSpecialtyFilter(
                r.assignedDoctorSpecialty!, spec.name,
                specialties: _specialties)) {
          return true;
        }
        if (r.assignedDoctorId != null && docIds.contains(r.assignedDoctorId)) {
          return true;
        }
        if (r.assignedDoctorName != null &&
            docNames.contains(r.assignedDoctorName!.toLowerCase())) {
          return true;
        }
        return MedicalSpecialtyModel.matchesSpecialtyFilter(
            r.problemCategory, spec.name,
            specialties: _specialties);
      }).toList();

      final confirmedAppointments = matchingRequests
          .where((r) =>
              r.status.toUpperCase() == 'CONFIRMED' ||
              r.confirmedTimeSlot != null)
          .length;

      return <String, dynamic>{
        'id': spec.id,
        'code': spec.code,
        'name': spec.name,
        'department': spec.department,
        'defaultQualifications': spec.defaultQualifications,
        'isActive': spec.isActive,
        'totalDoctors': matchingDocs.length,
        'verifiedDoctors': verifiedDocs,
        'availableDoctors': availableDocs,
        'consultations': matchingRequests.length,
        'totalConsultations': matchingRequests.length,
        'appointments': confirmedAppointments,
        'confirmedAppointments': confirmedAppointments,
      };
    }).toList();
  }

  // =========================================================================
  // CLINIC DOCTORS & MULTI-SPECIALTY CLINIC MANAGEMENT
  // =========================================================================

  /// Retrieve all doctors attached or associated with a specific clinic
  List<DoctorModel> getClinicDoctors(String clinicName) {
    final clean = clinicName.trim().toLowerCase();
    if (clean.isEmpty) return const [];
    final matchedClinic = _allClinics
        .where((c) => c.clinicName.trim().toLowerCase() == clean)
        .firstOrNull;
    if (matchedClinic != null) {
      return getDoctorsForClinic(matchedClinic);
    }
    const genericPlaceholders = {
      '',
      'independent practice',
      'gs health partner clinic',
      'gs health medical center',
      'gs health practice',
      'gs health care clinic',
    };
    if (genericPlaceholders.contains(clean)) return const [];
    return _allDoctors.where((d) {
      final docClinic = d.clinicName.trim().toLowerCase();
      return docClinic.isNotEmpty && docClinic == clean;
    }).toList();
  }

  /// Check if a doctor already exists in GS HEALTH by phone, email, or license
  DoctorModel? findExistingDoctor(
      {String? phone, String? email, String? licenseNumber}) {
    final cleanPhone = (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    final cleanEmail = (email ?? '').trim().toLowerCase();
    final cleanLicense = (licenseNumber ?? '').trim().toLowerCase();

    for (final doc in _allDoctors) {
      if (cleanEmail.isNotEmpty &&
          doc.email.trim().toLowerCase() == cleanEmail) {
        return doc;
      }
      final docPhone = doc.phone.replaceAll(RegExp(r'[^0-9]'), '');
      if (cleanPhone.length >= 10 &&
          docPhone.length >= 10 &&
          docPhone.endsWith(cleanPhone.substring(cleanPhone.length - 10))) {
        return doc;
      }
      if (cleanLicense.isNotEmpty &&
          doc.licenseNumber.trim().toLowerCase() == cleanLicense) {
        return doc;
      }
    }
    return null;
  }

  String _resolveClinicIdForAssociation(String clinicId, String clinicName) {
    final explicit = clinicId.trim();
    if (explicit.isNotEmpty &&
        explicit != 'default' &&
        !explicit.startsWith('LOCAL-')) {
      return explicit;
    }
    final cleanName = clinicName.trim().toLowerCase();
    if (cleanName.isNotEmpty) {
      for (final c in _allClinics) {
        if (c.clinicName.trim().toLowerCase() == cleanName &&
            c.id.trim().isNotEmpty &&
            !c.id.trim().startsWith('LOCAL-')) {
          return c.id.trim();
        }
      }
    }
    final authId = _authenticatedClinicId.trim();
    if (authId.isNotEmpty &&
        authId != 'default' &&
        !authId.startsWith('LOCAL-')) {
      return authId;
    }
    final sess = SessionService().currentSession;
    final sessClinicId =
        (sess?.metadata['clinicId'] ?? sess?.metadata['clinic_id'] ?? '')
            .toString()
            .trim();
    if (sessClinicId.isNotEmpty &&
        sessClinicId != 'default' &&
        !sessClinicId.startsWith('LOCAL-')) {
      return sessClinicId;
    }
    return '';
  }

  /// Associate an existing doctor with a clinic without creating a duplicate account (API-confirmed).
  Future<Map<String, dynamic>> associateDoctorWithClinicWithResult({
    required String doctorId,
    required String clinicName,
    String clinicId = '',
    String? specialty,
    String? consultationFee,
    List<String>? availableDays,
    List<String>? availableSlots,
  }) async {
    final idx =
        _allDoctors.indexWhere((d) => d.id == doctorId || d.userId == doctorId);
    if (idx == -1) {
      return {'success': false, 'message': 'Doctor record not found.'};
    }

    final resolvedClinicId =
        _resolveClinicIdForAssociation(clinicId, clinicName);
    final apiRes = await ApiService().associateClinicDoctorWithResult(
      clinicId: resolvedClinicId,
      doctorId: doctorId,
      clinicName: clinicName,
      specialty: specialty,
      consultationFee: consultationFee,
      availableDays: availableDays,
      availableSlots: availableSlots,
    );

    if (apiRes['success'] != true) {
      return {
        'success': false,
        if (apiRes['code'] != null) 'code': apiRes['code'],
        'message': apiRes['message']?.toString() ??
            'Failed to associate doctor with clinic.',
      };
    }

    final currentIdx =
        _allDoctors.indexWhere((d) => d.id == doctorId || d.userId == doctorId);
    if (currentIdx != -1) {
      final base = _allDoctors[currentIdx];
      final updatedSlots = (availableSlots != null && availableSlots.isNotEmpty)
          ? availableSlots
          : base.nextAvailableSlots;
      final updated = DoctorModel(
        id: base.id,
        userId: base.userId,
        clinicId:
            resolvedClinicId.isNotEmpty ? resolvedClinicId : base.clinicId,
        name: base.name,
        specialty: (specialty != null && specialty.trim().isNotEmpty)
            ? specialty.trim()
            : base.specialty,
        qualification: base.qualification,
        experienceYears: base.experienceYears,
        rating: base.rating,
        reviewCount: base.reviewCount,
        clinicName: clinicName.trim(),
        phone: base.phone,
        personalPhone: base.personalPhone,
        personalPhoneCountryCode: base.personalPhoneCountryCode,
        clinicPhone: base.clinicPhone,
        clinicPhoneCountryCode: base.clinicPhoneCountryCode,
        useSameContactNumber: base.useSameContactNumber,
        canViewPersonalPhone: base.canViewPersonalPhone,
        email: base.email,
        status: 'Available',
        accountStatus: base.accountStatus,
        onlineStatus: base.onlineStatus,
        verificationStatus: base.verificationStatus,
        nextAvailableSlots: updatedSlots,
        consultationFee:
            (consultationFee != null && consultationFee.trim().isNotEmpty)
                ? consultationFee.trim()
                : base.consultationFee,
        licenseNumber: base.licenseNumber,
        photoBytes: base.photoBytes,
        profileImageUrl: base.profileImageUrl,
        clinicAddress: base.clinicAddress,
        city: base.city,
        pincode: base.pincode,
        state: base.state,
        bio: base.bio,
        languages: base.languages,
        latitude: base.latitude,
        longitude: base.longitude,
        onlineConsultationEnabled: base.onlineConsultationEnabled,
        inPersonConsultationEnabled: base.inPersonConsultationEnabled,
        procedureFees: base.procedureFees,
      );
      _allDoctors[currentIdx] = updated;
      _saveToStorage();
      notifyListeners();
    }
    return {
      'success': true,
      'message': apiRes['message']?.toString() ??
          'Doctor associated with clinic successfully.',
    };
  }

  /// Associate an existing doctor with a clinic without creating a duplicate account
  Future<bool> associateDoctorWithClinic({
    required String doctorId,
    required String clinicName,
    String clinicId = '',
    String? specialty,
    String? consultationFee,
    List<String>? availableDays,
    List<String>? availableSlots,
  }) async {
    final res = await associateDoctorWithClinicWithResult(
      doctorId: doctorId,
      clinicName: clinicName,
      clinicId: clinicId,
      specialty: specialty,
      consultationFee: consultationFee,
      availableDays: availableDays,
      availableSlots: availableSlots,
    );
    return res['success'] == true;
  }

  /// Remove a doctor from a clinic without deleting their global account or patient records (API-confirmed).
  Future<Map<String, dynamic>> removeDoctorFromClinicWithResult({
    required String doctorId,
    required String clinicName,
    String clinicId = '',
  }) async {
    final idx =
        _allDoctors.indexWhere((d) => d.id == doctorId || d.userId == doctorId);
    if (idx == -1) {
      return {'success': false, 'message': 'Doctor record not found.'};
    }
    final resolvedClinicId = _resolveClinicIdForAssociation(
      clinicId.trim().isNotEmpty ? clinicId : _allDoctors[idx].clinicId,
      clinicName,
    );
    final apiRes = await ApiService().removeDoctorFromClinicWithResult(
      clinicId: resolvedClinicId,
      doctorId: doctorId,
    );
    if (apiRes['success'] != true) {
      return {
        'success': false,
        if (apiRes['code'] != null) 'code': apiRes['code'],
        'message': apiRes['message']?.toString() ??
            'Failed to remove doctor from clinic.',
      };
    }

    final currentIdx =
        _allDoctors.indexWhere((d) => d.id == doctorId || d.userId == doctorId);
    if (currentIdx != -1) {
      final base = _allDoctors[currentIdx];
      final updated = DoctorModel(
        id: base.id,
        userId: base.userId,
        clinicId: '',
        name: base.name,
        specialty: base.specialty,
        qualification: base.qualification,
        experienceYears: base.experienceYears,
        rating: base.rating,
        reviewCount: base.reviewCount,
        clinicName: 'Independent Practice',
        phone: base.phone,
        personalPhone: base.personalPhone,
        personalPhoneCountryCode: base.personalPhoneCountryCode,
        clinicPhone: base.clinicPhone,
        clinicPhoneCountryCode: base.clinicPhoneCountryCode,
        useSameContactNumber: base.useSameContactNumber,
        canViewPersonalPhone: base.canViewPersonalPhone,
        email: base.email,
        status: base.status,
        accountStatus: base.accountStatus,
        onlineStatus: base.onlineStatus,
        verificationStatus: base.verificationStatus,
        nextAvailableSlots: base.nextAvailableSlots,
        consultationFee: base.consultationFee,
        licenseNumber: base.licenseNumber,
        photoBytes: base.photoBytes,
        profileImageUrl: base.profileImageUrl,
        clinicAddress: base.clinicAddress,
        city: base.city,
        pincode: base.pincode,
        state: base.state,
        bio: base.bio,
        languages: base.languages,
        latitude: base.latitude,
        longitude: base.longitude,
        onlineConsultationEnabled: base.onlineConsultationEnabled,
        inPersonConsultationEnabled: base.inPersonConsultationEnabled,
        procedureFees: base.procedureFees,
      );
      _allDoctors[currentIdx] = updated;
      _saveToStorage();
      notifyListeners();
    }
    return {
      'success': true,
      'message': apiRes['message']?.toString() ??
          'Doctor removed from clinic successfully.',
    };
  }

  /// Remove a doctor from a clinic without deleting their global account or patient records
  Future<bool> removeDoctorFromClinic({
    required String doctorId,
    required String clinicName,
    String clinicId = '',
  }) async {
    final res = await removeDoctorFromClinicWithResult(
      doctorId: doctorId,
      clinicName: clinicName,
      clinicId: clinicId,
    );
    return res['success'] == true;
  }

  // ─────────────────────────────────────────────
  // CLINIC DASHBOARD HELPERS, DETAILS, BOOKINGS & AD REQUESTS
  // ─────────────────────────────────────────────

  static String _canonicalPhone10Local(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 14 && digits.startsWith('0091')) {
      return digits.substring(4);
    }
    if (digits.length == 13 && digits.startsWith('910')) {
      return digits.substring(3);
    }
    if (digits.length == 12 && digits.startsWith('91')) {
      return digits.substring(2);
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      return digits.substring(1);
    }
    if (digits.length > 10) return digits.substring(digits.length - 10);
    return digits;
  }

  static bool _isPlaceholderClinicName(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'patient' ||
        lower == 'clinic' ||
        lower == 'user' ||
        lower == 'doctor' ||
        lower == 'clinic workspace';
  }

  ClinicModel? resolveClinic({String? explicitClinicName}) {
    final session = SessionService().currentSession;
    final rawTargetName =
        (explicitClinicName ?? _authenticatedClinicName).trim();
    final targetName = _isPlaceholderClinicName(rawTargetName)
        ? ''
        : rawTargetName.toLowerCase();

    final candidateIds = <String>{
      if (_authenticatedClinicId.trim().isNotEmpty)
        _authenticatedClinicId.trim(),
      if ((session?.clinicId ?? '').trim().isNotEmpty)
        session!.clinicId!.trim(),
      if ((session?.canonicalUserId ?? '').trim().isNotEmpty)
        session!.canonicalUserId.trim(),
      if ((session?.userId ?? '').trim().isNotEmpty) session!.userId.trim(),
    };

    // 1. Authoritative match by clinic ID or linked owner user ID
    if (candidateIds.isNotEmpty) {
      final byId = _allClinics
          .where((c) =>
              candidateIds.contains(c.id.trim()) ||
              candidateIds.contains(c.userId.trim()))
          .firstOrNull;
      if (byId != null) return byId;
    }

    // 2. Match by registered clinic mobile number (canonical 10-digit)
    final candidatePhones = <String>{
      _canonicalPhone10Local(_authenticatedClinicPhone),
      _canonicalPhone10Local(session?.phone ?? ''),
      _canonicalPhone10Local(
          session?.metadata['clinicPhone']?.toString() ?? ''),
    }..removeWhere((p) => p.length < 10);

    if (candidatePhones.isNotEmpty) {
      final byPhone = _allClinics.where((c) {
        final cPhone10 = _canonicalPhone10Local(c.phone);
        return cPhone10.length >= 10 && candidatePhones.contains(cPhone10);
      }).firstOrNull;
      if (byPhone != null) return byPhone;
    }

    // 3. Match by explicit non-placeholder clinic name
    if (targetName.isNotEmpty) {
      final byName = _allClinics
          .where((c) => c.clinicName.trim().toLowerCase() == targetName)
          .firstOrNull;
      if (byName != null) return byName;
      final byContains = _allClinics
          .where((c) =>
              c.clinicName.trim().toLowerCase().contains(targetName) ||
              targetName.contains(c.clinicName.trim().toLowerCase()))
          .firstOrNull;
      if (byContains != null) return byContains;
    }
    return null;
  }

  Uint8List? clinicCoverBytesFor(String clinicId, String clinicName) {
    final idKey = clinicId.trim().toLowerCase();
    final nameKey = clinicName.trim().toLowerCase();
    return (idKey.isNotEmpty ? _clinicCoverBytesByKey[idKey] : null) ??
        (nameKey.isNotEmpty ? _clinicCoverBytesByKey[nameKey] : null) ??
        _authenticatedClinicCoverBytes;
  }

  String clinicCoverUrlFor(String clinicId, String clinicName,
      {String fallbackUrl = ''}) {
    final idKey = clinicId.trim().toLowerCase();
    final nameKey = clinicName.trim().toLowerCase();
    final cached = (idKey.isNotEmpty ? _clinicCoverUrlByKey[idKey] : null) ??
        (nameKey.isNotEmpty ? _clinicCoverUrlByKey[nameKey] : null);
    if (cached != null && cached.isNotEmpty) return cached;
    if (fallbackUrl.trim().isNotEmpty) return fallbackUrl.trim();
    if (_authenticatedClinicCoverUrl.trim().isNotEmpty &&
        (_authenticatedClinicId == clinicId ||
            _authenticatedClinicName.trim().toLowerCase() == nameKey)) {
      return _authenticatedClinicCoverUrl.trim();
    }
    return '';
  }

  bool isClinicFeaturedFor(String clinicId, String clinicName,
      {bool modelValue = false}) {
    final idKey = clinicId.trim().toLowerCase();
    final nameKey = clinicName.trim().toLowerCase();
    if (idKey.isNotEmpty && _clinicFeaturedByKey.containsKey(idKey)) {
      return _clinicFeaturedByKey[idKey] == true;
    }
    if (nameKey.isNotEmpty && _clinicFeaturedByKey.containsKey(nameKey)) {
      return _clinicFeaturedByKey[nameKey] == true;
    }
    if (modelValue) return true;
    if (_isClinicMode &&
        ((clinicId.isNotEmpty && _authenticatedClinicId == clinicId) ||
            (nameKey.isNotEmpty &&
                _authenticatedClinicName.trim().toLowerCase() == nameKey))) {
      return _authenticatedClinicIsFeatured;
    }
    return false;
  }

  String clinicFeaturedPlanFor(String clinicId, String clinicName,
      {String modelValue = ''}) {
    final idKey = clinicId.trim().toLowerCase();
    final nameKey = clinicName.trim().toLowerCase();
    final cached =
        (idKey.isNotEmpty ? _clinicFeaturedPlanByKey[idKey] : null) ??
            (nameKey.isNotEmpty ? _clinicFeaturedPlanByKey[nameKey] : null);
    if (cached != null && cached.isNotEmpty) return cached;
    if (modelValue.trim().isNotEmpty) return modelValue.trim();
    return _authenticatedClinicFeaturedPlan;
  }

  List<DoctorModel> clinicDoctorsFor(String clinicName) {
    final cleanClinic = clinicName.trim().toLowerCase();
    if (cleanClinic.isEmpty) return const [];
    final resolved = resolveClinic(explicitClinicName: clinicName);
    if (resolved != null) {
      return getDoctorsForClinic(resolved);
    }
    return _allDoctors.where((d) {
      final docClinic = d.clinicName.trim().toLowerCase();
      if (docClinic.isNotEmpty &&
          (docClinic == cleanClinic ||
              (cleanClinic.length > 3 && docClinic.contains(cleanClinic)))) {
        return true;
      }
      for (final ac in d.associatedClinics) {
        final acName =
            (ac['clinicName'] ?? ac['clinic_name'] ?? '').trim().toLowerCase();
        if (acName.isNotEmpty &&
            (acName == cleanClinic ||
                (cleanClinic.length > 3 && acName.contains(cleanClinic)))) {
          return true;
        }
      }
      return false;
    }).toList();
  }

  List<PatientConsultationRequest> clinicBookingsFor({
    String? clinicId,
    required String clinicName,
  }) {
    final cleanClinic = clinicName.trim().toLowerCase();
    final cleanClinicId = (clinicId ?? '').trim().toLowerCase();
    if (cleanClinic.isEmpty && cleanClinicId.isEmpty) return const [];

    final Map<String, PatientConsultationRequest> merged = {};
    for (final r in _requests) {
      merged[r.id] = r;
    }
    for (final r in _dentistAssignedRequests) {
      merged.putIfAbsent(r.id, () => r);
    }

    bool isGenericClinicPlaceholder(String name) {
      return name.isEmpty ||
          name == 'gs health practice' ||
          name == 'gs health partner clinic' ||
          name == 'independent practice';
    }

    return merged.values.where((req) {
      final reqClinicId = (req.clinicId ?? '').trim().toLowerCase();
      final reqClinic = req.displayDoctorClinic.trim().toLowerCase();
      final prefClinic = (req.preferredDoctorClinic ?? '').trim().toLowerCase();

      // 1. Strict clinic ID match when the booking carries an explicit clinic ID.
      // Prevents doctors who practice at multiple clinics from leaking another clinic's bookings.
      if (reqClinicId.isNotEmpty && cleanClinicId.isNotEmpty) {
        return reqClinicId == cleanClinicId;
      }

      // 2. Strict exact clinic name match (ignoring generic placeholders).
      final hasExplicitClinicName = !isGenericClinicPlaceholder(reqClinic) ||
          !isGenericClinicPlaceholder(prefClinic);
      if (hasExplicitClinicName) {
        if (cleanClinic.isEmpty) return false;
        return reqClinic == cleanClinic || prefClinic == cleanClinic;
      }

      return false;
    }).toList();
  }

  List<PatientReferral> clinicReferralsFor(
      {required String clinicName, String? clinicId}) {
    final cleanClinic = clinicName.trim().toLowerCase();
    final cleanClinicId = (clinicId ?? _authenticatedClinicId).trim();
    final sessUserId = (SessionService().currentSession?.userId ?? '').trim();
    if (cleanClinic.isEmpty && cleanClinicId.isEmpty) return const [];

    final ownClinicIds = <String>{
      if (cleanClinicId.isNotEmpty) cleanClinicId,
      if (_authenticatedClinicId.trim().isNotEmpty)
        _authenticatedClinicId.trim(),
      if (sessUserId.isNotEmpty) sessUserId,
    };
    ClinicModel? resolvedClinic = resolveClinic(explicitClinicName: clinicName);
    if (resolvedClinic == null && cleanClinicId.isNotEmpty) {
      for (final c in _allClinics) {
        if (c.id.trim() == cleanClinicId || c.userId.trim() == cleanClinicId) {
          resolvedClinic = c;
          break;
        }
      }
    }
    if (resolvedClinic != null) {
      if (resolvedClinic.id.trim().isNotEmpty) {
        ownClinicIds.add(resolvedClinic.id.trim());
      }
      if (resolvedClinic.userId.trim().isNotEmpty) {
        ownClinicIds.add(resolvedClinic.userId.trim());
      }
    }

    final ownClinicIdsLower = ownClinicIds.map((e) => e.toLowerCase()).toSet();
    final bool apiSyncedForThisClinic =
        (_clinicReferralsOwnerId.isNotEmpty &&
                ownClinicIdsLower.contains(_clinicReferralsOwnerId)) ||
            (cleanClinic.isNotEmpty &&
                _clinicReferralsOwnerName.isNotEmpty &&
                _clinicReferralsOwnerName == cleanClinic);

    final attachedDocs = resolvedClinic != null
        ? getDoctorsForClinic(resolvedClinic)
        : clinicDoctorsFor(clinicName);
    final docIds = <String>{
      for (final d in attachedDocs) ...[
        if (d.id.trim().isNotEmpty) d.id.trim(),
        if (d.userId.trim().isNotEmpty) d.userId.trim(),
      ]
    };
    final docNames = <String>{
      for (final d in attachedDocs)
        if (d.name.trim().isNotEmpty)
          d.name.replaceAll('Dr.', '').trim().toLowerCase(),
    };

    final Map<String, PatientReferral> result = {};
    final pool = [
      ..._clinicPatientReferrals,
      ..._myCreatedPatientReferrals,
      ..._adminPatientReferrals,
      ..._doctorReceivedPatientReferrals,
    ];
    for (final ref in pool) {
      final refSenderId = ref.referrerPatientId.trim();
      final refReferringClinicId = ref.referringClinicId.trim();
      final isOutgoing = ref.direction == 'outgoing' ||
          (refSenderId.isNotEmpty && ownClinicIds.contains(refSenderId)) ||
          (refReferringClinicId.isNotEmpty &&
              ownClinicIds.contains(refReferringClinicId)) ||
          (cleanClinic.isNotEmpty &&
              ref.normalizedReferrerType == 'Clinic' &&
              ref.displayReferrerName.trim().toLowerCase() == cleanClinic);

      final refClinicId = ref.clinicId.trim();
      final refClinic = ref.doctorClinicName.trim().toLowerCase();
      final refDocId = ref.doctorId.trim();
      final refDocName =
          ref.doctorName.replaceAll('Dr.', '').trim().toLowerCase();
      final matchesDestClinic = (refClinicId.isNotEmpty &&
              ownClinicIds.contains(refClinicId)) ||
          (cleanClinic.isNotEmpty &&
              refClinic.isNotEmpty &&
              (refClinic == cleanClinic ||
                  (cleanClinic.length > 3 && refClinic.contains(cleanClinic))));
      final matchesDoc = (refDocId.isNotEmpty && docIds.contains(refDocId)) ||
          (refDocName.isNotEmpty &&
              docNames.any((n) =>
                  refDocName == n ||
                  refDocName.contains(n) ||
                  n.contains(refDocName)));
      final matchesBackendScopedClinicList =
          apiSyncedForThisClinic && _clinicPatientReferrals.contains(ref);

      if (isOutgoing ||
          matchesDestClinic ||
          matchesDoc ||
          matchesBackendScopedClinicList) {
        if (ref.id.isNotEmpty && !result.containsKey(ref.id)) {
          result[ref.id] = ref;
        }
      }
    }
    final list = result.values.toList()
      ..sort((a, b) => b.referralDate.compareTo(a.referralDate));
    return list;
  }

  Future<Map<String, dynamic>> updateClinicDetails({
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
    String? previousClinicName,
    String? coverImageUrl,
    Uint8List? coverImageBytes,
    bool removeCoverPhoto = false,
    List<String>? departmentIds,
    List<String>? departments,
    bool? isFeatured,
    String? featuredPlan,
  }) async {
    final cleanName = clinicName.trim();
    final cleanLoc = location.trim();
    final prevName = (previousClinicName ?? _authenticatedClinicName).trim();

    int idx = _allClinics.indexWhere((c) =>
        (clinicId.trim().isNotEmpty && c.id == clinicId.trim()) ||
        (prevName.isNotEmpty &&
            c.clinicName.trim().toLowerCase() == prevName.toLowerCase()) ||
        (cleanName.isNotEmpty &&
            c.clinicName.trim().toLowerCase() == cleanName.toLowerCase()));

    String resolvedId = clinicId.trim();
    if (idx != -1) {
      resolvedId = _allClinics[idx].id;
    } else if (resolvedId.isEmpty && _authenticatedClinicId.trim().isNotEmpty) {
      resolvedId = _authenticatedClinicId.trim();
    }

    final apiRes = await _api.updateClinicProfileApi(
      clinicId: resolvedId,
      clinicName: cleanName,
      location: cleanLoc,
      city: city,
      district: district,
      state: state,
      pincode: pincode,
      country: country,
      latitude: latitude,
      longitude: longitude,
      placeId: placeId,
      clearLocation: clearLocation,
      coverImageUrl: removeCoverPhoto ? null : coverImageUrl,
      removeCoverPhoto: removeCoverPhoto,
      departmentIds: departmentIds,
      departments: departments,
      isFeatured: isFeatured,
      featuredPlan: featuredPlan,
    );

    if (apiRes['success'] != true) {
      return {
        'success': false,
        'clinicId': resolvedId,
        if (apiRes['code'] != null) 'code': apiRes['code'],
        'message':
            apiRes['message']?.toString() ?? 'Failed to update clinic details.',
        'apiResult': apiRes,
      };
    }

    if (cleanName.isNotEmpty) {
      _authenticatedClinicName = cleanName;
    }
    _authenticatedClinicLocation = cleanLoc;
    if (resolvedId.isNotEmpty) {
      _authenticatedClinicId = resolvedId;
    }
    if (removeCoverPhoto) {
      _authenticatedClinicCoverUrl = '';
      _authenticatedClinicCoverBytes = null;
    } else {
      if (coverImageUrl != null) {
        _authenticatedClinicCoverUrl = coverImageUrl.trim();
      }
      if (coverImageBytes != null) {
        _authenticatedClinicCoverBytes = coverImageBytes;
      }
    }
    if (isFeatured != null) {
      _authenticatedClinicIsFeatured = isFeatured;
    }
    if (featuredPlan != null) {
      _authenticatedClinicFeaturedPlan = featuredPlan.trim();
    }

    final idKey = resolvedId.trim().toLowerCase();
    final nameKey = cleanName.toLowerCase();
    final prevKey = prevName.toLowerCase();
    for (final key in {idKey, nameKey, prevKey}) {
      if (key.isEmpty) continue;
      if (removeCoverPhoto) {
        _clinicCoverUrlByKey.remove(key);
        _clinicCoverBytesByKey.remove(key);
      } else {
        if (coverImageBytes != null) {
          _clinicCoverBytesByKey[key] = coverImageBytes;
        }
        if (coverImageUrl != null && coverImageUrl.trim().isNotEmpty) {
          _clinicCoverUrlByKey[key] = coverImageUrl.trim();
        }
      }
      if (isFeatured != null) _clinicFeaturedByKey[key] = isFeatured;
      if (featuredPlan != null && featuredPlan.trim().isNotEmpty) {
        _clinicFeaturedPlanByKey[key] = featuredPlan.trim();
      }
    }

    idx = _allClinics.indexWhere((c) =>
        (resolvedId.isNotEmpty && c.id == resolvedId) ||
        (prevName.isNotEmpty &&
            c.clinicName.trim().toLowerCase() == prevName.toLowerCase()) ||
        (cleanName.isNotEmpty &&
            c.clinicName.trim().toLowerCase() == cleanName.toLowerCase()));

    if (idx != -1) {
      final base = _allClinics[idx];
      resolvedId = base.id;
      _allClinics[idx] = ClinicModel(
        id: base.id,
        userId: base.userId,
        clinicName: cleanName.isNotEmpty ? cleanName : base.clinicName,
        location: cleanLoc.isNotEmpty ? cleanLoc : base.location,
        clinicAddress: cleanLoc.isNotEmpty ? cleanLoc : base.clinicAddress,
        city: city != null ? city.trim() : base.city,
        district: district != null ? district.trim() : base.district,
        state: state != null ? state.trim() : base.state,
        pincode: pincode != null ? pincode.trim() : base.pincode,
        country: (country != null && country.trim().isNotEmpty)
            ? country.trim()
            : base.country,
        placeId: placeId != null ? placeId.trim() : base.placeId,
        latitude: clearLocation ? latitude : (latitude ?? base.latitude),
        longitude: clearLocation ? longitude : (longitude ?? base.longitude),
        associatedDoctorsCount: base.associatedDoctorsCount,
        phone: base.phone,
        email: base.email,
        coverImageUrl: removeCoverPhoto
            ? ''
            : (coverImageUrl != null && coverImageUrl.trim().isNotEmpty
                ? coverImageUrl.trim()
                : base.coverImageUrl),
        isFeatured: isFeatured ?? base.isFeatured,
        featuredPlan:
            featuredPlan != null ? featuredPlan.trim() : base.featuredPlan,
        rating: base.rating,
        reviewsCount: base.reviewsCount,
        verified: base.verified,
        verificationStatus: base.verificationStatus,
        services: departments != null
            ? (List<String>.from(departments)
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
            : base.services,
        departmentIds: departmentIds != null
            ? List<String>.from(departmentIds)
            : base.departmentIds,
        pricing: base.pricing,
      );
    } else if (cleanName.isNotEmpty) {
      resolvedId = resolvedId.isNotEmpty
          ? resolvedId
          : 'LOCAL-CLN-${DateTime.now().millisecondsSinceEpoch}';
      _authenticatedClinicId = resolvedId;
      _allClinics.insert(
        0,
        ClinicModel(
          id: resolvedId,
          clinicName: cleanName,
          location: cleanLoc,
          clinicAddress: cleanLoc,
          city: (city ?? '').trim(),
          district: (district ?? '').trim(),
          state: (state ?? '').trim(),
          pincode: (pincode ?? '').trim(),
          country: (country != null && country.trim().isNotEmpty)
              ? country.trim()
              : 'India',
          placeId: (placeId ?? '').trim(),
          latitude: latitude,
          longitude: longitude,
          coverImageUrl: _authenticatedClinicCoverUrl,
          isFeatured: _authenticatedClinicIsFeatured,
          featuredPlan: _authenticatedClinicFeaturedPlan,
          services: departments != null
              ? (List<String>.from(departments)
                ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())))
              : const [],
          departmentIds: departmentIds != null
              ? List<String>.from(departmentIds)
              : const [],
        ),
      );
    }

    // Keep linked doctors' clinicName aligned when a clinic renames itself
    if (prevName.isNotEmpty &&
        cleanName.isNotEmpty &&
        prevName.toLowerCase() != cleanName.toLowerCase()) {
      for (var i = 0; i < _allDoctors.length; i++) {
        final d = _allDoctors[i];
        if (d.clinicName.trim().toLowerCase() == prevName.toLowerCase()) {
          _allDoctors[i] = DoctorModel(
            id: d.id,
            userId: d.userId,
            clinicId: d.clinicId,
            name: d.name,
            specialty: d.specialty,
            qualification: d.qualification,
            experienceYears: d.experienceYears,
            rating: d.rating,
            reviewCount: d.reviewCount,
            clinicName: cleanName,
            phone: d.phone,
            personalPhone: d.personalPhone,
            personalPhoneCountryCode: d.personalPhoneCountryCode,
            clinicPhone: d.clinicPhone,
            clinicPhoneCountryCode: d.clinicPhoneCountryCode,
            useSameContactNumber: d.useSameContactNumber,
            canViewPersonalPhone: d.canViewPersonalPhone,
            email: d.email,
            status: d.status,
            accountStatus: d.accountStatus,
            onlineStatus: d.onlineStatus,
            verificationStatus: d.verificationStatus,
            nextAvailableSlots: d.nextAvailableSlots,
            consultationFee: d.consultationFee,
            licenseNumber: d.licenseNumber,
            photoBytes: d.photoBytes,
            profileImageUrl: d.profileImageUrl,
            clinicAddress: cleanLoc.isNotEmpty ? cleanLoc : d.clinicAddress,
            city: d.city,
            pincode: d.pincode,
            state: d.state,
            bio: d.bio,
            languages: d.languages,
            latitude: d.latitude,
            longitude: d.longitude,
            onlineConsultationEnabled: d.onlineConsultationEnabled,
            inPersonConsultationEnabled: d.inPersonConsultationEnabled,
            procedureFees: d.procedureFees,
          );
        }
      }
    }

    await _saveToStorage();
    notifyListeners();
    return {'success': true, 'clinicId': resolvedId, 'apiResult': apiRes};
  }

  Future<Map<String, dynamic>> confirmBookingByClinic(String requestId) async {
    final reqIdx = _requests.indexWhere((r) => r.id == requestId);
    final assignedIdx =
        _dentistAssignedRequests.indexWhere((r) => r.id == requestId);
    if (reqIdx == -1 && assignedIdx == -1) {
      return {'success': false, 'message': 'Booking not found.'};
    }

    String patientName = 'Patient';
    String patientId = '';
    String? slot;
    String? dateStr;

    if (reqIdx != -1) {
      patientName = _requests[reqIdx].patientName;
      patientId = _requests[reqIdx].patientId ?? '';
      slot = _requests[reqIdx].confirmedTimeSlot;
      dateStr = _requests[reqIdx].confirmedDate;
    }
    if (assignedIdx != -1) {
      patientName = _dentistAssignedRequests[assignedIdx].patientName;
      patientId = _dentistAssignedRequests[assignedIdx].patientId ?? patientId;
      slot ??= _dentistAssignedRequests[assignedIdx].confirmedTimeSlot;
      dateStr ??= _dentistAssignedRequests[assignedIdx].confirmedDate;
    }

    Map<String, dynamic> apiRes;
    try {
      apiRes = await _api.acceptAppointment(requestId);
      if (apiRes['success'] != true &&
          (apiRes['statusCode'] == 404 ||
              (apiRes['message']
                      ?.toString()
                      .toLowerCase()
                      .contains('not found') ??
                  false))) {
        apiRes = await _api.acceptProblemRequest(
          requestId: requestId,
          timeSlot: slot,
          date: dateStr,
        );
      }
    } catch (e) {
      return {'success': false, 'message': 'Failed to confirm booking: $e'};
    }

    if (apiRes['success'] != true) {
      return {
        'success': false,
        'statusCode': apiRes['statusCode'],
        'message':
            apiRes['message']?.toString() ?? 'Failed to confirm booking.',
      };
    }

    if (reqIdx != -1) {
      _requests[reqIdx].status = 'Confirmed';
    }
    if (assignedIdx != -1) {
      _dentistAssignedRequests[assignedIdx].status = 'Confirmed';
    }

    addNotification(
      recipientRole: 'Patient',
      recipientId: patientId.isNotEmpty ? patientId : patientName,
      title: 'Appointment Confirmed',
      message: 'Your clinic booking has been confirmed.',
    );

    await _saveToStorage();
    await syncAppointmentsFromApi();
    notifyListeners();
    return {
      'success': true,
      'message': apiRes['message']?.toString() ?? 'Booking confirmed.',
      if (apiRes['whatsappNotification'] is Map)
        'whatsappNotification':
            Map<String, dynamic>.from(apiRes['whatsappNotification'] as Map),
    };
  }

  Future<Map<String, dynamic>> cancelBookingByClinic(
    String requestId, {
    String? reason,
  }) async {
    final reqIdx = _requests.indexWhere((r) => r.id == requestId);
    final assignedIdx =
        _dentistAssignedRequests.indexWhere((r) => r.id == requestId);
    if (reqIdx == -1 && assignedIdx == -1) {
      return {'success': false, 'message': 'Booking not found.'};
    }

    final cleanReason = (reason ?? '').trim();
    String patientName = 'Patient';
    String patientId = '';

    if (reqIdx != -1) {
      patientName = _requests[reqIdx].patientName;
      patientId = _requests[reqIdx].patientId ?? '';
    }
    if (assignedIdx != -1) {
      patientName = _dentistAssignedRequests[assignedIdx].patientName;
      patientId = _dentistAssignedRequests[assignedIdx].patientId ?? patientId;
    }

    Map<String, dynamic> apiRes;
    try {
      apiRes = await _api.cancelAppointment(requestId);
    } catch (e) {
      return {'success': false, 'message': 'Failed to cancel booking: $e'};
    }

    if (apiRes['success'] != true) {
      return {
        'success': false,
        'statusCode': apiRes['statusCode'],
        'message': apiRes['message']?.toString() ?? 'Failed to cancel booking.',
      };
    }

    if (reqIdx != -1) {
      _requests[reqIdx].status = 'Cancelled';
      if (cleanReason.isNotEmpty) {
        _requests[reqIdx].adminNotes = 'Cancelled by clinic: $cleanReason';
      }
    }
    if (assignedIdx != -1) {
      _dentistAssignedRequests[assignedIdx].status = 'Cancelled';
      if (cleanReason.isNotEmpty) {
        _dentistAssignedRequests[assignedIdx].adminNotes =
            'Cancelled by clinic: $cleanReason';
      }
    }

    addNotification(
      recipientRole: 'Patient',
      recipientId: patientId.isNotEmpty ? patientId : patientName,
      title: 'Appointment Cancelled',
      message: cleanReason.isNotEmpty
          ? 'Your clinic booking was cancelled ($cleanReason).'
          : 'Your clinic booking was cancelled.',
    );

    await _saveToStorage();
    await syncAppointmentsFromApi();
    notifyListeners();
    return {
      'success': true,
      'message': apiRes['message']?.toString() ?? 'Booking cancelled.'
    };
  }

  Future<Map<String, dynamic>> submitClinicAdRequest({
    required String clinicName,
    required String headline,
    required String targetAudience,
    String? notes,
  }) async {
    final cleanClinic =
        clinicName.trim().isEmpty ? 'Clinic' : clinicName.trim();
    final cleanHeadline = headline.trim();
    final cleanNotes = (notes ?? '').trim();

    final apiRes = await _api.submitClinicAdRequest(
      clinicName: cleanClinic,
      headline: cleanHeadline,
      targetAudience: targetAudience.trim(),
      notes: cleanNotes,
    );

    if (apiRes['success'] != true) {
      return {
        'success': false,
        'statusCode': apiRes['statusCode'],
        'message': apiRes['message']?.toString() ??
            'Failed to submit sponsored banner request.',
      };
    }

    final summaryMsg = cleanNotes.isNotEmpty
        ? '$cleanClinic requested a GS HEALTH sponsored banner for $targetAudience: "$cleanHeadline" ($cleanNotes).'
        : '$cleanClinic requested a GS HEALTH sponsored banner for $targetAudience: "$cleanHeadline".';

    addNotification(
      recipientRole: 'Admin',
      recipientId: 'ALL_ADMINS',
      title: 'Sponsored Banner Request',
      message: summaryMsg,
    );

    return {
      'success': true,
      'message': apiRes['message']?.toString() ??
          'Sponsored banner request submitted.',
      'notification': apiRes['notification'],
    };
  }
}
