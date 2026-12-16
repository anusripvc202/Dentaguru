import '../services/patient_problem_service.dart';

/// Privacy-safe doctor search matcher shared by Find Doctors (Mobile & Web) and API fallback.
///
/// Matches doctor name, specialty, clinic, location, pincode, qualification, languages,
/// AND normalized mobile numbers (full, partial >=3 digits, spaces, dashes, `+91`, leading `0`),
/// plus combined multi-token queries (e.g., `"Cardiology 91234"` or `"Arjun +91 91234 56780"`).
///
/// Privacy invariant:
/// - Never searches private `personalPhone` unless [includePersonalPhone] is explicitly true
///   (i.e. authorized Admin/Sub-Admin or Doctor self with `canViewPersonalPhone == true`).
class DoctorSearchHelper {
  DoctorSearchHelper._();

  static final RegExp _hasLetters = RegExp(r'[a-zA-Z]');
  static final RegExp _hasDigits = RegExp(r'\d');
  static final RegExp _nonDigits = RegExp(r'[^0-9]');
  static final RegExp _phoneChunk = RegExp(r'^[+\d().-]+$');
  static final RegExp _leadingZeros = RegExp(r'^0+');

  static ({String digits, String subscriber})? normalizePhoneQuery(
    String rawToken, {
    int minDigits = 3,
  }) {
    final trimmed = rawToken.trim();
    if (trimmed.isEmpty || _hasLetters.hasMatch(trimmed)) return null;

    final digits = trimmed.replaceAll(_nonDigits, '');
    if (digits.isEmpty) return null;

    String subscriber = digits;
    if (trimmed.startsWith('+91')) {
      subscriber = digits.length > 2 ? digits.substring(2) : '';
    } else if (trimmed.startsWith('+')) {
      if (digits.length > 10) {
        subscriber = digits.substring(digits.length - 10);
      } else {
        if (digits.length < minDigits + 2) return null;
        subscriber = digits;
      }
    } else if (digits.length == 12 && digits.startsWith('91')) {
      subscriber = digits.substring(2);
    } else if (digits.length == 11 && digits.startsWith('0')) {
      subscriber = digits.substring(1);
    } else if (digits.length >= 12 && digits.startsWith('00')) {
      final stripped = digits.replaceFirst(_leadingZeros, '');
      subscriber = (stripped.length == 12 && stripped.startsWith('91'))
          ? stripped.substring(2)
          : stripped;
    }

    if (subscriber.length < minDigits || subscriber.length > 15) {
      return null;
    }
    return (digits: digits, subscriber: subscriber);
  }

  static void _addPhoneVariants(
    Set<String> out,
    String rawPhone, {
    String countryCode = '+91',
  }) {
    final clean = rawPhone.trim();
    if (clean.isEmpty) return;
    final digits = clean.replaceAll(_nonDigits, '');
    if (digits.isEmpty) return;

    out.add(digits);
    final ccDigits = countryCode.replaceAll(_nonDigits, '');
    final effectiveCc = ccDigits.isNotEmpty ? ccDigits : '91';

    if (digits.length == 10) {
      out.add('$effectiveCc$digits');
    } else if (digits.length > 10) {
      out.add(digits.substring(digits.length - 10));
      if (digits.startsWith('0')) {
        final stripped = digits.replaceFirst(_leadingZeros, '');
        if (stripped.isNotEmpty) out.add(stripped);
      }
    }
  }

  static Set<String> extractPhoneCandidatesFromDoctor(
    DoctorModel d, {
    required bool includePersonalPhone,
  }) {
    final candidates = <String>{};
    _addPhoneVariants(candidates, d.clinicPhone, countryCode: d.clinicPhoneCountryCode);
    _addPhoneVariants(candidates, d.phone, countryCode: d.clinicPhoneCountryCode);

    if (includePersonalPhone && d.personalPhone.trim().isNotEmpty) {
      _addPhoneVariants(
        candidates,
        d.personalPhone,
        countryCode: d.personalPhoneCountryCode,
      );
    }
    return candidates;
  }

  static bool _isPhoneChunk(String part) =>
      part.isNotEmpty && !_hasLetters.hasMatch(part) && _phoneChunk.hasMatch(part);

  static List<String> tokenizeQuery(String rawQuery) {
    final parts = rawQuery.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final tokens = <String>[];
    for (final part in parts) {
      if (tokens.isNotEmpty && _isPhoneChunk(part) && _isPhoneChunk(tokens.last)) {
        tokens[tokens.length - 1] = '${tokens.last} $part';
      } else {
        tokens.add(part);
      }
    }
    return tokens;
  }

  static bool _matchesPhoneCandidates(
    Set<String> candidates,
    String rawToken, {
    int minPhoneDigits = 3,
  }) {
    if (candidates.isEmpty) return false;
    final norm = normalizePhoneQuery(rawToken, minDigits: minPhoneDigits);
    if (norm == null) return false;

    for (final candidate in candidates) {
      if (candidate.contains(norm.subscriber)) return true;
      if (norm.digits.length >= 10 && candidate.contains(norm.digits)) return true;
    }
    return false;
  }

  static bool _matchesDoctorModelText(DoctorModel d, String q) {
    return d.name.toLowerCase().contains(q) ||
        d.specialty.toLowerCase().contains(q) ||
        d.clinicName.toLowerCase().contains(q) ||
        d.clinicAddress.toLowerCase().contains(q) ||
        d.city.toLowerCase().contains(q) ||
        d.state.toLowerCase().contains(q) ||
        d.pincode.toLowerCase().contains(q) ||
        d.qualification.toLowerCase().contains(q) ||
        d.languages.any((l) => l.toLowerCase().contains(q));
  }

  static bool matchesDoctorModel(
    DoctorModel d,
    String rawQuery, {
    bool includePersonalPhone = false,
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final lower = trimmed.toLowerCase();
    if (_matchesDoctorModelText(d, lower)) return true;

    final phoneCandidates = extractPhoneCandidatesFromDoctor(
      d,
      includePersonalPhone: includePersonalPhone,
    );
    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (_matchesDoctorModelText(d, tok.toLowerCase())) return true;
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }

  /// Matches raw Supabase fallback doctor rows (public clinic phone ONLY — never private `users.phone`).
  static bool matchesRawDoctorMap(
    dynamic d,
    String rawQuery, {
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;
    if (d is! Map) return false;

    final u = d['users'] is Map ? d['users'] as Map : const {};
    final c = d['clinics'] is Map ? d['clinics'] as Map : const {};

    bool matchesText(String q) {
      return (u['name'] ?? d['name'] ?? '').toString().toLowerCase().contains(q) ||
          (d['speciality'] ?? d['specialty'] ?? '').toString().toLowerCase().contains(q) ||
          (c['clinic_name'] ?? d['clinicName'] ?? d['clinic_name'] ?? '').toString().toLowerCase().contains(q) ||
          (c['address'] ?? c['location'] ?? d['clinic_address'] ?? d['clinicAddress'] ?? d['location'] ?? '')
              .toString()
              .toLowerCase()
              .contains(q) ||
          (d['city'] ?? c['city'] ?? u['city'] ?? '').toString().toLowerCase().contains(q) ||
          (d['district'] ?? c['district'] ?? '').toString().toLowerCase().contains(q) ||
          (d['state'] ?? c['state'] ?? u['state'] ?? '').toString().toLowerCase().contains(q) ||
          (d['pincode'] ?? c['pincode'] ?? u['pincode'] ?? '').toString().toLowerCase().contains(q);
    }

    if (matchesText(trimmed.toLowerCase())) return true;

    final candidates = <String>{};
    final cc = (d['clinic_phone_country_code'] ?? d['clinicPhoneCountryCode'] ?? '+91').toString();
    _addPhoneVariants(candidates, (d['clinic_phone'] ?? d['clinicPhone'] ?? '').toString(), countryCode: cc);
    _addPhoneVariants(candidates, (d['clinicPhoneFormatted'] ?? '').toString(), countryCode: cc);
    _addPhoneVariants(candidates, (c['phone'] ?? '').toString(), countryCode: cc);

    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(candidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (matchesText(tok.toLowerCase())) return true;
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(candidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }

  static bool _matchesClinicModelText(
    ClinicModel c,
    String q, {
    List<DoctorModel> associatedDoctors = const [],
  }) {
    return c.clinicName.toLowerCase().contains(q) ||
        c.clinicAddress.toLowerCase().contains(q) ||
        c.location.toLowerCase().contains(q) ||
        c.city.toLowerCase().contains(q) ||
        c.district.toLowerCase().contains(q) ||
        c.state.toLowerCase().contains(q) ||
        c.pincode.toLowerCase().contains(q) ||
        c.services.any((s) => s.toLowerCase().contains(q)) ||
        associatedDoctors.any(
          (d) => d.name.toLowerCase().contains(q) || d.specialty.toLowerCase().contains(q),
        );
  }

  /// Matches a [ClinicModel] against text (clinic name, address, pincode, services, associated doctors)
  /// AND normalized clinic contact phone numbers (full, partial >=3 digits, `+91`, spaces, hyphens).
  static bool matchesClinicModel(
    ClinicModel c,
    String rawQuery, {
    List<DoctorModel> associatedDoctors = const [],
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final lower = trimmed.toLowerCase();
    if (_matchesClinicModelText(c, lower, associatedDoctors: associatedDoctors)) {
      return true;
    }

    final phoneCandidates = <String>{};
    _addPhoneVariants(phoneCandidates, c.phone);
    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (_matchesClinicModelText(c, tok.toLowerCase(), associatedDoctors: associatedDoctors)) {
        return true;
      }
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }
}
