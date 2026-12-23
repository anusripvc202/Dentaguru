import '../models/referral_model.dart';
import '../services/patient_problem_service.dart';

/// Search intent categories shared across Find Doctors (frontend & backend parity).
enum DoctorSearchIntent {
  none,
  phoneOrPincode,
  doctorPrefix,
  clinic,
  plainText,
}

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
  static final RegExp _doctorTitlePrefix = RegExp(r'^(?:(?:dr\.?|doctor)\s+)+', caseSensitive: false);
  static final RegExp _doctorTitleToken = RegExp(r'^(?:dr\.?|doctor)$', caseSensitive: false);
  static final RegExp _doctorPrefixedQuery = RegExp(r'^(?:dr\.?|doctor)\s+\S', caseSensitive: false);
  static final RegExp _clinicFacilityKeyword = RegExp(
    r'\b(?:clinic|clinics|hospital|hospitals|center|centre|studio|dental|polyclinic|diagnostics|diagnostic|lab|labs|pharmacy|medicals|healthcare|institute|foundation|multispecialty|multispeciality)\b',
    caseSensitive: false,
  );

  /// Deterministically classifies Find Doctors search intent:
  /// - [DoctorSearchIntent.none]: empty query
  /// - [DoctorSearchIntent.phoneOrPincode]: numeric / phone-formatted input (e.g., `500100`, `7095015195`)
  /// - [DoctorSearchIntent.doctorPrefix]: explicitly prefixed doctor query (e.g., `Dr. Sri`, `Doctor Loke`)
  /// - [DoctorSearchIntent.clinic]: contains a facility keyword (e.g., `Srinus Clinic`) or exact full clinic name
  /// - [DoctorSearchIntent.plainText]: partial name / specialty / location text (e.g., `sri`, `rag`, `Cardiology`)
  static DoctorSearchIntent classifySearchIntent(
    String rawQuery, {
    Iterable<String> exactClinicNames = const [],
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return DoctorSearchIntent.none;
    if (!_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed)) {
      return DoctorSearchIntent.phoneOrPincode;
    }
    if (_doctorPrefixedQuery.hasMatch(trimmed)) {
      return DoctorSearchIntent.doctorPrefix;
    }
    if (_clinicFacilityKeyword.hasMatch(trimmed)) {
      return DoctorSearchIntent.clinic;
    }
    final lower = trimmed.toLowerCase();
    for (final name in exactClinicNames) {
      if (name.trim().toLowerCase() == lower) {
        return DoctorSearchIntent.clinic;
      }
    }
    return DoctorSearchIntent.plainText;
  }

  /// Strict doctor-name-only matcher (ignores clinic name, address, specialty, etc.).
  static bool matchesDoctorNameOnly(DoctorModel d, String rawQuery) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    if (_matchesDoctorName(d.name, d.displayFullName, lower)) return true;

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;
    final nonTitleTokens = tokens.where((t) => !_isDoctorTitleToken(t)).toList();
    final effective = nonTitleTokens.isNotEmpty ? nonTitleTokens : tokens;
    return effective.every((t) => _matchesDoctorName(d.name, d.displayFullName, t.toLowerCase()));
  }

  /// Matches doctor specialty, department, qualification, or spoken languages only.
  static bool matchesDoctorSpecialtyOrQualification(DoctorModel d, String rawQuery) {
    final trimmed = rawQuery.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    bool check(String tok) =>
        d.specialty.toLowerCase().contains(tok) ||
        d.department.toLowerCase().contains(tok) ||
        d.qualification.toLowerCase().contains(tok) ||
        d.languages.any((l) => l.toLowerCase().contains(tok));
    if (check(trimmed)) return true;
    final tokens = tokenizeQuery(trimmed);
    return tokens.length > 1 && tokens.every((t) => check(t.toLowerCase()));
  }

  /// Matches exact city/district/state OR a multi-word address phrase (never a single short token
  /// matching a clinic name or address fragment such as `"sri"`).
  static bool matchesDoctorLocationOnly(
    DoctorModel d,
    String rawQuery, {
    List<ClinicModel> knownClinics = const [],
  }) {
    final trimmed = rawQuery.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    final city = d.city.trim().toLowerCase();
    final district = d.district.trim().toLowerCase();
    final state = d.state.trim().toLowerCase();
    if ((city.isNotEmpty && city == trimmed) ||
        (district.isNotEmpty && district == trimmed) ||
        (state.isNotEmpty && state == trimmed)) {
      return true;
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length >= 2) {
      final addr = '${d.clinicAddress} $city $district $state'.toLowerCase();
      if (addr.contains(trimmed) || tokens.every((t) => addr.contains(t.toLowerCase()))) {
        return true;
      }
      for (final c in knownClinics) {
        final cid = c.id.trim();
        final cuid = c.userId.trim();
        final isLinked = (d.clinicId.trim().isNotEmpty &&
                (cid == d.clinicId.trim() || cuid == d.clinicId.trim())) ||
            d.associatedClinics.any((a) =>
                _isActiveAssociation(a) &&
                ((cid.isNotEmpty && (a['clinicId'] ?? '').trim() == cid) ||
                    (cuid.isNotEmpty && (a['clinicId'] ?? '').trim() == cuid)));
        if (!isLinked) continue;
        final cAddr = '${c.clinicAddress} ${c.location} ${c.city} ${c.district} ${c.state}'.toLowerCase();
        if (cAddr.contains(trimmed) || tokens.every((t) => cAddr.contains(t.toLowerCase()))) {
          return true;
        }
      }
    }
    return false;
  }

  /// Matches clinic name (partial substring or multi-token match) for fallback clinic discovery
  /// when a plain-text search (e.g., `"gls"`) matches no doctor name, specialty, or location.
  static bool matchesClinicNameOnly(ClinicModel c, String rawQuery) {
    final trimmed = rawQuery.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    final name = c.clinicName.trim().toLowerCase();
    if (name.isEmpty) return false;
    if (name.contains(trimmed)) return true;
    final tokens = tokenizeQuery(trimmed);
    return tokens.length > 1 && tokens.every((t) => name.contains(t.toLowerCase()));
  }

  /// Matches a doctor's own clinic name or any active linked clinic name (partial or multi-token).
  /// Used only as the final fallback after doctor name, specialty/qualification, and location.
  static bool matchesDoctorClinicNameOnly(
    DoctorModel d,
    String rawQuery, {
    List<ClinicModel> knownClinics = const [],
  }) {
    final trimmed = rawQuery.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    final tokens = tokenizeQuery(trimmed);
    bool matchName(String rawName) {
      final name = rawName.trim().toLowerCase();
      if (name.isEmpty) return false;
      if (name.contains(trimmed)) return true;
      return tokens.length > 1 && tokens.every((t) => name.contains(t.toLowerCase()));
    }

    if (matchName(d.clinicName)) return true;

    final activeAssocs = d.associatedClinics.where(_isActiveAssociation).toList();
    for (final assoc in activeAssocs) {
      if (matchName(assoc['clinicName'] ?? '')) return true;
    }

    if (knownClinics.isNotEmpty) {
      final cleanDocCid = d.clinicId.trim();
      final cleanDocCname = d.clinicName.trim().toLowerCase();
      final assocIds = activeAssocs
          .map((a) => (a['clinicId'] ?? '').trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final assocNames = activeAssocs
          .map((a) => (a['clinicName'] ?? '').trim().toLowerCase())
          .where((n) => n.isNotEmpty)
          .toSet();
      for (final c in knownClinics) {
        final cid = c.id.trim();
        final cuid = c.userId.trim();
        final cname = c.clinicName.trim().toLowerCase();
        final isLinked = (cleanDocCid.isNotEmpty && (cid == cleanDocCid || cuid == cleanDocCid)) ||
            (cid.isNotEmpty && assocIds.contains(cid)) ||
            (cuid.isNotEmpty && assocIds.contains(cuid)) ||
            (cleanDocCid.isEmpty && cleanDocCname.isNotEmpty && cname == cleanDocCname) ||
            (cname.isNotEmpty && assocNames.contains(cname));
        if (isLinked && matchName(c.clinicName)) return true;
      }
    }
    return false;
  }

  /// Filters doctors by deterministic search intent.
  /// For [DoctorSearchIntent.plainText] (e.g., `"sri"`, `"rag"`, `"gls"`), enforces strict priority:
  /// 1) doctor name ONLY -> 2) specialty/qualification/language -> 3) exact city/state or multi-word address
  /// -> 4) partial clinic name fallback (when [includeClinicNameFallback] is true, so typing `"gls"` finds
  /// `"GLS DENTAL LASER & IMPLANT CENTRE"` doctors without overriding doctor-name matches like `"sri"` -> `"Dr. Sri"`).
  static List<DoctorModel> filterDoctorsBySearchIntent(
    List<DoctorModel> doctors,
    String rawQuery, {
    required bool includePersonalPhone,
    bool includeClinicNameFallback = true,
    List<ClinicModel> knownClinics = const [],
    Iterable<String> exactClinicNames = const [],
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return doctors;

    final intent = classifySearchIntent(
      trimmed,
      exactClinicNames: exactClinicNames.isNotEmpty
          ? exactClinicNames
          : knownClinics.map((c) => c.clinicName),
    );

    if (intent == DoctorSearchIntent.phoneOrPincode ||
        intent == DoctorSearchIntent.clinic) {
      return doctors
          .where((d) => matchesDoctorModel(
                d,
                trimmed,
                includePersonalPhone: includePersonalPhone,
                knownClinics: knownClinics,
              ))
          .toList();
    }
    if (intent == DoctorSearchIntent.doctorPrefix) {
      return doctors.where((d) => matchesDoctorNameOnly(d, trimmed)).toList();
    }

    final nameMatches = doctors.where((d) => matchesDoctorNameOnly(d, trimmed)).toList();
    if (nameMatches.isNotEmpty) return nameMatches;

    final specMatches =
        doctors.where((d) => matchesDoctorSpecialtyOrQualification(d, trimmed)).toList();
    if (specMatches.isNotEmpty) return specMatches;

    final locMatches = doctors
        .where((d) => matchesDoctorLocationOnly(d, trimmed, knownClinics: knownClinics))
        .toList();
    if (locMatches.isNotEmpty) return locMatches;

    if (!includeClinicNameFallback) {
      return const <DoctorModel>[];
    }

    return doctors
        .where((d) => matchesDoctorClinicNameOnly(d, trimmed, knownClinics: knownClinics))
        .toList();
  }

  static String _stripDoctorTitlePrefix(String raw) =>
      raw.trim().replaceFirst(_doctorTitlePrefix, '').trim();

  static bool _isDoctorTitleToken(String token) =>
      _doctorTitleToken.hasMatch(token.trim());

  static bool _isActiveAssociation(Map<String, String> assoc) {
    final status = (assoc['status'] ?? '').trim().toUpperCase();
    return status != 'REMOVED' && status != 'INACTIVE';
  }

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
    List<ClinicModel> knownClinics = const [],
  }) {
    final candidates = <String>{};
    _addPhoneVariants(candidates, d.clinicPhone, countryCode: d.clinicPhoneCountryCode);
    _addPhoneVariants(candidates, d.phone, countryCode: d.clinicPhoneCountryCode);

    for (final assoc in d.associatedClinics) {
      if (!_isActiveAssociation(assoc)) continue;
      _addPhoneVariants(candidates, assoc['phone'] ?? '', countryCode: d.clinicPhoneCountryCode);
    }
    if (knownClinics.isNotEmpty) {
      for (final resolved in d.resolveAssociatedClinicContacts(knownClinics)) {
        _addPhoneVariants(candidates, resolved['phone'] ?? '', countryCode: d.clinicPhoneCountryCode);
      }
    }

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

  static bool _matchesDoctorName(String rawName, String rawFullName, String q) {
    final lowerName = rawName.toLowerCase();
    final lowerFull = rawFullName.toLowerCase();
    final strippedName = _stripDoctorTitlePrefix(lowerName);
    final strippedFull = _stripDoctorTitlePrefix(lowerFull);
    final strippedQ = _stripDoctorTitlePrefix(q);

    bool matches(String needle) =>
        lowerName.contains(needle) ||
        lowerFull.contains(needle) ||
        (strippedName.isNotEmpty && strippedName.contains(needle)) ||
        (strippedFull.isNotEmpty && strippedFull.contains(needle));

    if (matches(q)) return true;
    if (strippedQ.isNotEmpty && strippedQ != q && matches(strippedQ)) return true;
    return false;
  }

  static bool _matchesDoctorModelText(
    DoctorModel d,
    String q, {
    List<ClinicModel> knownClinics = const [],
  }) {
    if (_matchesDoctorName(d.name, d.displayFullName, q) ||
        d.specialty.toLowerCase().contains(q) ||
        d.department.toLowerCase().contains(q) ||
        d.clinicName.toLowerCase().contains(q) ||
        d.clinicAddress.toLowerCase().contains(q) ||
        d.city.toLowerCase().contains(q) ||
        d.district.toLowerCase().contains(q) ||
        d.state.toLowerCase().contains(q) ||
        d.pincode.toLowerCase().contains(q) ||
        d.qualification.toLowerCase().contains(q) ||
        d.languages.any((l) => l.toLowerCase().contains(q))) {
      return true;
    }

    final activeAssocs = d.associatedClinics.where(_isActiveAssociation).toList();
    for (final assoc in activeAssocs) {
      if ((assoc['clinicName'] ?? '').toLowerCase().contains(q) ||
          (assoc['clinicAddress'] ?? '').toLowerCase().contains(q) ||
          (assoc['city'] ?? '').toLowerCase().contains(q) ||
          (assoc['district'] ?? '').toLowerCase().contains(q) ||
          (assoc['pincode'] ?? '').toLowerCase().contains(q)) {
        return true;
      }
    }

    if (knownClinics.isNotEmpty) {
      final cleanDocCid = d.clinicId.trim();
      final cleanDocCname = d.clinicName.trim().toLowerCase();
      final assocIds = activeAssocs
          .map((a) => (a['clinicId'] ?? '').trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final assocNames = activeAssocs
          .map((a) => (a['clinicName'] ?? '').trim().toLowerCase())
          .where((n) => n.isNotEmpty)
          .toSet();
      for (final c in knownClinics) {
        final cid = c.id.trim();
        final cuid = c.userId.trim();
        final cname = c.clinicName.trim().toLowerCase();
        final isLinked = (cleanDocCid.isNotEmpty && (cid == cleanDocCid || cuid == cleanDocCid)) ||
            (cid.isNotEmpty && assocIds.contains(cid)) ||
            (cuid.isNotEmpty && assocIds.contains(cuid)) ||
            (cleanDocCid.isEmpty && cleanDocCname.isNotEmpty && cname == cleanDocCname) ||
            (cname.isNotEmpty && assocNames.contains(cname));
        if (!isLinked) continue;
        if (c.clinicName.toLowerCase().contains(q) ||
            c.clinicAddress.toLowerCase().contains(q) ||
            c.location.toLowerCase().contains(q) ||
            c.city.toLowerCase().contains(q) ||
            c.district.toLowerCase().contains(q) ||
            c.state.toLowerCase().contains(q) ||
            c.pincode.toLowerCase().contains(q)) {
          return true;
        }
      }
    }

    return false;
  }

  static bool matchesDoctorModel(
    DoctorModel d,
    String rawQuery, {
    bool includePersonalPhone = false,
    int minPhoneDigits = 3,
    List<ClinicModel> knownClinics = const [],
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final lower = trimmed.toLowerCase();
    if (_matchesDoctorModelText(d, lower, knownClinics: knownClinics)) return true;

    final phoneCandidates = extractPhoneCandidatesFromDoctor(
      d,
      includePersonalPhone: includePersonalPhone,
      knownClinics: knownClinics,
    );
    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    final nonTitleTokens = tokens.where((tok) => !_isDoctorTitleToken(tok)).toList();
    final effectiveTokens = nonTitleTokens.isNotEmpty ? nonTitleTokens : tokens;

    return effectiveTokens.every((tok) {
      if (_matchesDoctorModelText(d, tok.toLowerCase(), knownClinics: knownClinics)) return true;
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

  static bool _matchesClinicOwnText(ClinicModel c, String q) {
    return c.clinicName.toLowerCase().contains(q) ||
        c.clinicAddress.toLowerCase().contains(q) ||
        c.location.toLowerCase().contains(q) ||
        c.city.toLowerCase().contains(q) ||
        c.district.toLowerCase().contains(q) ||
        c.state.toLowerCase().contains(q) ||
        c.pincode.toLowerCase().contains(q) ||
        c.services.any((s) => s.toLowerCase().contains(q));
  }

  static bool _matchesAssociatedDoctorText(DoctorModel d, String q) {
    return _matchesDoctorName(d.name, d.displayFullName, q) ||
        d.specialty.toLowerCase().contains(q) ||
        d.pincode.toLowerCase().contains(q) ||
        d.city.toLowerCase().contains(q);
  }

  static bool _matchesClinicModelText(
    ClinicModel c,
    String q, {
    List<DoctorModel> associatedDoctors = const [],
  }) {
    return _matchesClinicOwnText(c, q) ||
        associatedDoctors.any((d) => _matchesAssociatedDoctorText(d, q));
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

    final unmatchedTokens = tokens.where((tok) {
      if (_matchesClinicOwnText(c, tok.toLowerCase())) return false;
      if (!_hasLetters.hasMatch(tok) &&
          _hasDigits.hasMatch(tok) &&
          _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits)) {
        return false;
      }
      return true;
    }).toList();

    if (unmatchedTokens.isEmpty) return true;

    final nonTitleDocTokens = unmatchedTokens.where((tok) => !_isDoctorTitleToken(tok)).toList();
    final effectiveDocTokens = nonTitleDocTokens.isNotEmpty ? nonTitleDocTokens : unmatchedTokens;

    return associatedDoctors.any(
      (d) => effectiveDocTokens.every((tok) => _matchesAssociatedDoctorText(d, tok.toLowerCase())),
    );
  }

  /// Universal patient record matcher supporting name, normalized phone (`+91`, `0`, spaces, hyphens),
  /// pincode, city, district, state, address, email, and patient/appointment/request ID.
  static bool matchesPatientFields({
    required String rawQuery,
    String id = '',
    String name = '',
    String phone = '',
    String email = '',
    String city = '',
    String district = '',
    String state = '',
    String pincode = '',
    String address = '',
    List<String> extraIds = const [],
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final lower = trimmed.toLowerCase();
    final textFields = <String>[
      id,
      name,
      email,
      city,
      district,
      state,
      pincode,
      address,
      ...extraIds,
    ].map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();

    bool matchesText(String q) => textFields.any((f) => f.contains(q));
    if (matchesText(lower)) return true;

    final phoneCandidates = <String>{};
    _addPhoneVariants(phoneCandidates, phone);

    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (matchesText(tok.toLowerCase())) return true;
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }

  /// Universal referral matcher supporting referral ID, patient name/mobile, doctor name,
  /// clinic name, specialty, referrer name/mobile, city, district, pincode, status, and reason.
  static bool matchesReferralModel(
    PatientReferral ref,
    String rawQuery, {
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final textFields = <String>[
      ref.id,
      ref.referralCode,
      ref.displayReferralId,
      ref.appointmentId ?? '',
      ref.referredPatientId ?? '',
      ref.referredPatientName,
      ref.doctorName,
      ref.doctorSpecialty,
      ref.doctorClinicName,
      ref.doctorCity,
      ref.doctorPincode,
      ref.doctorLocation,
      ref.destinationClinicName,
      ref.destinationClinicAddress,
      ref.destinationClinicCity,
      ref.destinationClinicDistrict,
      ref.destinationClinicState,
      ref.destinationClinicPincode,
      ref.referrerClinicName,
      ref.referrerSpecialty,
      ref.requiredSpecialist,
      ref.displayReferrerName,
      ref.referredPatientCity,
      ref.referredPatientDistrict,
      ref.referredPatientState,
      ref.referredPatientPincode,
      ref.referredPatientLocation,
      ref.referralReason,
      ref.clinicalComplaint,
      ref.status,
    ].map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();

    bool matchesText(String q) => textFields.any((f) => f.contains(q));
    if (matchesText(trimmed.toLowerCase())) return true;

    final phoneCandidates = <String>{};
    _addPhoneVariants(phoneCandidates, ref.referredPatientMobile);
    _addPhoneVariants(phoneCandidates, ref.referrerPatientPhone);
    _addPhoneVariants(phoneCandidates, ref.displayReferrerPhone);
    _addPhoneVariants(phoneCandidates, ref.doctorPhone);
    _addPhoneVariants(phoneCandidates, ref.destinationClinicPhone);

    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (matchesText(tok.toLowerCase())) return true;
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }

  /// Universal shared medical record matcher for Doctor & Clinic record screens.
  static bool matchesSharedRecordMap(
    Map<String, dynamic> r,
    String rawQuery, {
    int minPhoneDigits = 3,
  }) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;

    final textFields = <String>[
      (r['id'] ?? '').toString(),
      (r['patientId'] ?? r['patient_id'] ?? '').toString(),
      (r['appointmentId'] ?? r['appointment_id'] ?? '').toString(),
      (r['referralId'] ?? r['referral_id'] ?? '').toString(),
      (r['requestId'] ?? r['request_id'] ?? '').toString(),
      (r['title'] ?? '').toString(),
      (r['category'] ?? '').toString(),
      (r['diagnosis'] ?? r['notes'] ?? '').toString(),
      (r['patientName'] ?? r['patient_name'] ?? r['sharedByPatientName'] ?? '').toString(),
      (r['doctorName'] ?? r['doctor_name'] ?? r['dentistName'] ?? r['dentist_name'] ?? '').toString(),
      (r['clinicName'] ?? r['clinic_name'] ?? '').toString(),
      (r['specialty'] ?? r['speciality'] ?? '').toString(),
      (r['city'] ?? '').toString(),
      (r['district'] ?? '').toString(),
      (r['state'] ?? '').toString(),
      (r['pincode'] ?? '').toString(),
      (r['address'] ?? r['location'] ?? '').toString(),
    ].map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();

    bool matchesText(String q) => textFields.any((f) => f.contains(q));
    if (matchesText(trimmed.toLowerCase())) return true;

    final phoneCandidates = <String>{};
    _addPhoneVariants(phoneCandidates, (r['patientPhone'] ?? r['patient_phone'] ?? r['phone'] ?? '').toString());
    _addPhoneVariants(phoneCandidates, (r['clinicPhone'] ?? r['clinic_phone'] ?? '').toString());
    _addPhoneVariants(phoneCandidates, (r['doctorPhone'] ?? r['doctor_phone'] ?? '').toString());

    final isPurePhoneLike = !_hasLetters.hasMatch(trimmed) && _hasDigits.hasMatch(trimmed);
    if (isPurePhoneLike) {
      return _matchesPhoneCandidates(phoneCandidates, trimmed, minPhoneDigits: minPhoneDigits);
    }

    final tokens = tokenizeQuery(trimmed);
    if (tokens.length <= 1) return false;

    return tokens.every((tok) {
      if (matchesText(tok.toLowerCase())) return true;
      if (!_hasLetters.hasMatch(tok) && _hasDigits.hasMatch(tok)) {
        return _matchesPhoneCandidates(phoneCandidates, tok, minPhoneDigits: minPhoneDigits);
      }
      return false;
    });
  }
}
