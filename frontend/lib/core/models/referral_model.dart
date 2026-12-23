const List<String> referralStatuses = [
  'Pending',
  'Accepted',
  'Rejected',
  'Contacted',
  'Completed',
];

class PatientReferral {
  final String id;
  final String referrerPatientId;
  final String referrerPatientName;
  final String referrerPatientPhone;
  final String referrerPatientEmail;
  final String referrerType; // 'Doctor' | 'Clinic' | 'Patient' | 'Other'
  final String referrerClinicName;
  final String referrerSpecialty;
  final String destinationClinicName;
  final String destinationClinicAddress;
  final String destinationClinicBuildingStreet;
  final String destinationClinicAreaLocality;
  final String destinationClinicCity;
  final String destinationClinicDistrict;
  final String destinationClinicState;
  final String destinationClinicPincode;
  final String destinationClinicCountry;
  final double? destinationClinicLatitude;
  final double? destinationClinicLongitude;
  final String destinationClinicPlaceId;
  final String destinationClinicMapsUrl;
  final String destinationClinicPhone;

  final String? referredPatientId;
  final String referredPatientName;
  final String referredPatientMobile;
  final String referredPatientEmail;
  final String referredPatientAge;
  final String referredPatientGender;
  final String referredPatientCity;
  final String referredPatientState;
  final String referredPatientDistrict;
  final String? patientDistrictId;
  final String districtIdentificationStatus;
  final String referredPatientPincode;
  final String referredPatientLocation;
  final List<String> referredPatientLanguages;

  final String requiredSpecialist;
  final String clinicalComplaint;
  final String referralReason;
  final String notes;
  final String preferredAppointmentDate;
  final String preferredAppointmentTime;
  final String consultationMode;
  final String? appointmentId;
  final String appointmentStatus;
  final String appointmentDate;
  final String appointmentTime;
  final String appointmentConsultationMode;
  final String? acceptedByDoctorId;
  final String acceptedByDoctorName;
  final String patientNotificationStatus;
  final String acceptedWhatsAppPreview;
  final Map<String, dynamic> whatsappDeliverySummary;
  final String direction; // 'incoming' | 'outgoing' | ''
  final String destinationType; // 'clinic' | 'doctor'
  final String referringClinicId;

  final String doctorId;
  final String clinicId;
  final String doctorName;
  final String doctorSpecialty;
  final String doctorClinicName;
  final String doctorCity;
  final String doctorPincode;
  final String doctorLocation;
  final String doctorPhone;
  final List<String> doctorLanguages;

  final String status; // 'Pending' | 'Accepted' | 'Rejected'
  final String? rejectionReason;
  final String whatsappStatus; // 'Pending' | 'Sent' | 'Delivered' | 'Failed' | 'ManualShareOpened' | 'NotConfigured' | 'BlockedInTestingMode' | 'NotSent'
  final String whatsappRecipient;
  final String whatsappMessageId;
  final DateTime? whatsappSentAt;
  final String whatsappProvider;
  final String whatsappDeliveryMethod; // 'whatsapp_business_api' | 'manual_whatsapp_link' | 'none'
  final int? whatsappApiStatusCode;
  final String whatsappApiResponse;
  final String? whatsappError;
  final String? whatsappFailureReason;
  final bool? whatsappProviderConfigured;
  final String whatsappManualFallbackUrl;
  final bool whatsappDeliveryConfirmed;
  final String referralCode;
  final bool referredPatientAccountDeleted;
  final bool doctorAccountDeleted;
  final bool referrerAccountDeleted;
  final DateTime referralDate;
  final DateTime createdAt;
  final DateTime updatedAt;

  String get displayReferralId {
    final code = referralCode.trim();
    if (code.isNotEmpty) return code.toUpperCase();
    final clean = id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '').toUpperCase();
    if (clean.isEmpty) return 'REF-PENDING';
    return 'REF-${clean.length > 8 ? clean.substring(0, 8) : clean}';
  }

  String get displayReferrerName {
    final raw = referrerPatientName.trim();
    final lower = raw.toLowerCase();
    if (raw.isEmpty || lower == 'patient referrer' || lower == 'null') {
      return 'Not Available';
    }
    return raw;
  }

  static bool _isMissingSpecialtyPlaceholder(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.isEmpty ||
        lower == 'null' ||
        lower == 'undefined' ||
        lower == 'none' ||
        lower == 'n/a' ||
        lower == 'na' ||
        lower == 'not available' ||
        lower == 'specialization not available' ||
        lower == 'speciality not available' ||
        lower == 'specialist consultation' ||
        lower == 'clinic referral';
  }

  /// Displays the doctor's actual registered specialization (never guesses Cardiology).
  /// Returns `'Specialization not available'` when missing or blank on legacy records.
  String get displayDoctorSpecialty {
    final docSpec = doctorSpecialty.trim();
    if (!_isMissingSpecialtyPlaceholder(docSpec)) {
      return docSpec;
    }
    final reqSpec = requiredSpecialist.trim();
    if (!_isMissingSpecialtyPlaceholder(reqSpec) &&
        reqSpec.toLowerCase() != 'specialist consultation' &&
        reqSpec.toLowerCase() != 'clinic referral') {
      return reqSpec;
    }
    return 'Specialization not available';
  }

  String get displayReferrerPhone {
    final raw = referrerPatientPhone.trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') {
      return 'Not Available';
    }
    return raw;
  }

  String get displayPatientPhone {
    final raw = referredPatientMobile.trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') {
      return 'Not Available';
    }
    return raw;
  }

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

  static List<String> parsePatientLanguages(dynamic raw, {dynamic preferredFallback}) {
    final collected = <String>[];
    void addFrom(dynamic input) {
      if (input == null) return;
      if (input is List) {
        for (final item in input) {
          addFrom(item);
        }
      } else {
        final s = input.toString().trim();
        if (s.isEmpty || _placeholderLanguages.contains(s.toLowerCase())) return;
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

  List<String> get cleanReferredPatientLanguages =>
      parsePatientLanguages(referredPatientLanguages);

  bool get hasReferredPatientPreferredLanguage =>
      cleanReferredPatientLanguages.isNotEmpty;

  String get displayReferredPatientPreferredLanguage =>
      cleanReferredPatientLanguages.isNotEmpty
          ? cleanReferredPatientLanguages.join(', ')
          : 'Not Provided';

  bool get hasCallableReferrerPhone =>
      referrerPatientPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

  bool get hasCallablePatientPhone =>
      referredPatientMobile.replaceAll(RegExp(r'\D'), '').length >= 7;

  bool get hasCallableDoctorPhone =>
      doctorPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

  bool get hasCallableClinicPhone =>
      destinationClinicPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

  String get effectiveDestinationClinicName {
    final primary = destinationClinicName.trim();
    if (primary.isNotEmpty) return primary;
    return doctorClinicName.trim();
  }

  String get effectiveDestinationClinicAddress {
    final direct = destinationClinicAddress.trim();
    if (direct.isNotEmpty) return direct;
    final parts = <String>[];
    void addUnique(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (!parts.any((p) => p.toLowerCase().contains(lower))) {
        parts.add(clean);
      }
    }
    addUnique(destinationClinicBuildingStreet);
    addUnique(destinationClinicAreaLocality);
    addUnique(destinationClinicCity.isNotEmpty ? destinationClinicCity : doctorCity);
    if (destinationClinicDistrict.isNotEmpty &&
        destinationClinicDistrict.toLowerCase() != destinationClinicCity.toLowerCase()) {
      addUnique(destinationClinicDistrict);
    }
    addUnique(destinationClinicState);
    addUnique(destinationClinicPincode.isNotEmpty ? destinationClinicPincode : doctorPincode);
    if (parts.isNotEmpty) return parts.join(', ');
    return doctorLocation.trim();
  }

  bool get hasDestinationClinicCoords =>
      destinationClinicLatitude != null &&
      destinationClinicLongitude != null &&
      destinationClinicLatitude!.isFinite &&
      destinationClinicLongitude!.isFinite;

  String get effectiveWhatsAppRecipient =>
      whatsappRecipient.trim().isNotEmpty ? whatsappRecipient.trim() : referredPatientMobile.trim();

  bool get hasPreferredSlot =>
      preferredAppointmentDate.trim().isNotEmpty || preferredAppointmentTime.trim().isNotEmpty;

  bool get isAcceptedLifecycle {
    final s = status.trim().toLowerCase();
    return s == 'accepted' || s == 'contacted' || s == 'completed';
  }

  String get effectiveAppointmentDate =>
      appointmentDate.trim().isNotEmpty ? appointmentDate.trim() : preferredAppointmentDate.trim();

  String get effectiveAppointmentTime =>
      appointmentTime.trim().isNotEmpty ? appointmentTime.trim() : preferredAppointmentTime.trim();

  String get effectiveConsultationMode {
    if (appointmentConsultationMode.trim().isNotEmpty) return appointmentConsultationMode.trim();
    if (consultationMode.trim().isNotEmpty) return consultationMode.trim();
    return 'In-Person';
  }

  String get effectiveAppointmentReference =>
      (appointmentId != null && appointmentId!.trim().isNotEmpty) ? appointmentId!.trim() : displayReferralId;

  String get effectiveAcceptedByDoctorName {
    if (acceptedByDoctorName.trim().isNotEmpty) return acceptedByDoctorName.trim();
    if (isAcceptedLifecycle && doctorName.trim().isNotEmpty) return doctorName.trim();
    return '';
  }

  bool get hasBookedAppointment =>
      (appointmentId != null && appointmentId!.trim().isNotEmpty) ||
      appointmentStatus.trim().isNotEmpty;

  String get bookedDoctorName => effectiveAcceptedByDoctorName;

  String get effectiveBookedDoctorName =>
      effectiveAcceptedByDoctorName.isNotEmpty ? effectiveAcceptedByDoctorName : doctorName.trim();

  /// Resolves the public destination clinic contact number (strictly never doctor personal phone).
  String get effectiveDestinationClinicPhone {
    if (destinationClinicPhone.trim().isNotEmpty) return destinationClinicPhone.trim();
    if (doctorPhone.trim().isNotEmpty) return doctorPhone.trim();
    return '';
  }

  String buildAcceptedWhatsAppMessage({String? clinicContactOverride}) {
    final clinicContactLabel = (clinicContactOverride != null && clinicContactOverride.trim().isNotEmpty)
        ? clinicContactOverride.trim()
        : effectiveDestinationClinicPhone;
    if (acceptedWhatsAppPreview.trim().isNotEmpty) {
      final serverPreview = acceptedWhatsAppPreview.trim();
      if (clinicContactLabel.isNotEmpty &&
          !serverPreview.toLowerCase().contains('clinic contact:') &&
          !serverPreview.contains(clinicContactLabel)) {
        final clinicLineRegex = RegExp(r'^Clinic:.*$', multiLine: true);
        if (clinicLineRegex.hasMatch(serverPreview)) {
          return serverPreview.replaceFirstMapped(
            clinicLineRegex,
            (m) => '${m.group(0)}\nClinic Contact: $clinicContactLabel',
          );
        }
      }
      return serverPreview;
    }
    final cleanDoc = effectiveAcceptedByDoctorName.isNotEmpty
        ? effectiveAcceptedByDoctorName
        : (doctorName.trim().isNotEmpty ? doctorName.trim() : 'Specialist Doctor');
    final doctorLabel = (cleanDoc.toLowerCase().startsWith('dr.') || cleanDoc.toLowerCase().startsWith('dr '))
        ? cleanDoc
        : 'Dr. $cleanDoc';
    final clinicLabel = effectiveDestinationClinicName.isNotEmpty
        ? effectiveDestinationClinicName
        : 'GS Health Partner Clinic';
    final addrLabel = effectiveDestinationClinicAddress.isNotEmpty
        ? effectiveDestinationClinicAddress
        : 'Address available in GS Health App';
    final dateLabel = effectiveAppointmentDate.isNotEmpty ? effectiveAppointmentDate : 'To be confirmed';
    final timeLabel = effectiveAppointmentTime.isNotEmpty ? effectiveAppointmentTime : 'To be confirmed';
    final modeLabel = effectiveConsultationMode;
    final refLabel = effectiveAppointmentReference;
    final mapsUrl = destinationClinicMapsUrl.trim();

    final lines = <String>[
      'Hello ${referredPatientName.trim().isNotEmpty ? referredPatientName.trim() : 'Patient'},',
      '',
      'Your referral request has been accepted by $doctorLabel.',
      '',
      'Your appointment has been confirmed.',
      '',
      'Clinic: $clinicLabel',
      if (clinicContactLabel.isNotEmpty) 'Clinic Contact: $clinicContactLabel',
      'Address: $addrLabel',
      'Date: $dateLabel',
      'Time: $timeLabel',
      'Consultation: $modeLabel',
      '',
      'Appointment Reference: $refLabel',
      if (mapsUrl.isNotEmpty) 'Clinic Location: $mapsUrl',
      '',
      'Thank you for choosing GS Health.',
    ];
    return lines.join('\n');
  }

  String get displayPreferredSlot {
    final parts = [
      if (preferredAppointmentDate.trim().isNotEmpty) preferredAppointmentDate.trim(),
      if (preferredAppointmentTime.trim().isNotEmpty) preferredAppointmentTime.trim(),
    ];
    if (parts.isEmpty) return '';
    final mode = consultationMode.trim();
    return mode.isNotEmpty ? '${parts.join(' • ')} ($mode)' : parts.join(' • ');
  }

  /// Formats and validates the REFERRED patient's mobile number with country code for WhatsApp (E.164 digits without '+').
  /// Returns empty string if missing or invalid. Never uses the referring patient's number.
  String get formattedReferredWhatsAppDigits {
    final digits = referredPatientMobile.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) return '';
    if (digits.length == 10) {
      if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return '';
      return '91$digits';
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      final sub = digits.substring(1);
      return RegExp(r'^[6-9]\d{9}$').hasMatch(sub) ? '91$sub' : '';
    }
    if (digits.length >= 10 && digits.length <= 15 && !digits.startsWith('0')) {
      return digits;
    }
    return '';
  }

  /// Builds a direct `https://wa.me/<referredPhone>?text=<message>` URI for manual WhatsApp fallback sharing.
  Uri? buildManualWhatsAppUri({String? customMessage}) {
    final digits = formattedReferredWhatsAppDigits;
    if (digits.isEmpty) return null;
    final msg = (customMessage != null && customMessage.trim().isNotEmpty)
        ? customMessage.trim()
        : buildAcceptedWhatsAppMessage();
    return Uri.https('wa.me', '/$digits', {'text': msg});
  }

  /// Truthful human-readable WhatsApp status label — NEVER claims "Delivered" unless confirmed.
  String get displayWhatsAppStatusLabel {
    final s = whatsappStatus.trim().toLowerCase();
    if (s == 'delivered') return 'Delivered';
    if (s == 'sent') return 'Sent (Awaiting Delivery Confirmation)';
    if (s == 'manualshareopened') return 'Manual Share (Opened in WhatsApp — Not API Verified)';
    if (s == 'failed') return 'Failed';
    if (s == 'invalidphone') return 'Invalid Mobile Number';
    if (s == 'notconfigured') return 'API Unavailable (Not Configured)';
    if (s == 'blockedintestingmode') return 'Paused in Testing Mode';
    if (s == 'blockedbytestallowlist') return 'Blocked (Not in Staging Test Allowlist)';
    if (s == 'consentnotgranted') return 'Skipped (Consent Not Granted)';
    if (s == 'norecipientphone') return 'No Recipient Phone';
    if (s == 'notsent') return 'Not Sent';
    if (s == 'deduplicated') return 'Sent (Deduplicated)';
    return whatsappStatus.trim().isEmpty ? 'Pending' : whatsappStatus.trim();
  }

  String get displayWhatsAppDeliveryMethodLabel {
    final m = whatsappDeliveryMethod.trim().toLowerCase();
    if (m == 'manual_whatsapp_link' || whatsappStatus.trim().toLowerCase() == 'manualshareopened') {
      return 'Manual WhatsApp Chat (Doctor Shared)';
    }
    if (m == 'whatsapp_business_api' || whatsappProvider == 'meta_cloud_api' || whatsappProvider == 'twilio_whatsapp') {
      return 'WhatsApp Business API';
    }
    return 'Not Dispatched';
  }

  String get effectiveWhatsAppFailureReason {
    final primary = (whatsappFailureReason ?? '').trim();
    if (primary.isNotEmpty) return primary;
    return (whatsappError ?? '').trim();
  }

  String get normalizedReferrerType {
    final t = referrerType.trim();
    final lower = t.toLowerCase();
    if (lower == 'doctor' || lower == 'dentist') return 'Doctor';
    if (lower == 'clinic' || lower == 'clinic_admin') return 'Clinic';
    if (lower == 'patient') return 'Patient';
    if (lower == 'other') return 'Other';
    if (displayReferrerName.toLowerCase().startsWith('dr.') ||
        displayReferrerName.toLowerCase().startsWith('dr ')) {
      return 'Doctor';
    }
    return 'Other';
  }

  PatientReferral({
    required this.id,
    required this.referrerPatientId,
    this.referrerPatientName = 'Not Available',
    this.referrerPatientPhone = '',
    this.referrerPatientEmail = '',
    this.referrerType = 'Other',
    this.referrerClinicName = '',
    this.referrerSpecialty = '',
    this.destinationClinicName = '',
    this.destinationClinicAddress = '',
    this.destinationClinicBuildingStreet = '',
    this.destinationClinicAreaLocality = '',
    this.destinationClinicCity = '',
    this.destinationClinicDistrict = '',
    this.destinationClinicState = '',
    this.destinationClinicPincode = '',
    this.destinationClinicCountry = 'India',
    this.destinationClinicLatitude,
    this.destinationClinicLongitude,
    this.destinationClinicPlaceId = '',
    this.destinationClinicMapsUrl = '',
    this.destinationClinicPhone = '',
    this.referredPatientId,
    required this.referredPatientName,
    required this.referredPatientMobile,
    this.referredPatientEmail = '',
    this.referredPatientAge = '',
    this.referredPatientGender = '',
    this.referredPatientCity = '',
    this.referredPatientState = '',
    this.referredPatientDistrict = '',
    this.patientDistrictId,
    this.districtIdentificationStatus = 'UNVERIFIED',
    this.referredPatientPincode = '',
    this.referredPatientLocation = '',
    this.referredPatientLanguages = const [],
    required this.requiredSpecialist,
    required this.clinicalComplaint,
    this.referralReason = '',
    this.notes = '',
    this.preferredAppointmentDate = '',
    this.preferredAppointmentTime = '',
    this.consultationMode = '',
    this.appointmentId,
    this.appointmentStatus = '',
    this.appointmentDate = '',
    this.appointmentTime = '',
    this.appointmentConsultationMode = '',
    this.acceptedByDoctorId,
    this.acceptedByDoctorName = '',
    this.patientNotificationStatus = '',
    this.acceptedWhatsAppPreview = '',
    this.whatsappDeliverySummary = const {},
    this.direction = '',
    this.destinationType = '',
    this.referringClinicId = '',
    this.doctorId = '',
    this.clinicId = '',
    this.doctorName = 'Any available specialist',
    this.doctorSpecialty = '',
    this.doctorClinicName = '',
    this.doctorCity = '',
    this.doctorPincode = '',
    this.doctorLocation = '',
    this.doctorPhone = '',
    this.doctorLanguages = const ['English'],
    this.status = 'Pending',
    this.rejectionReason,
    this.whatsappStatus = 'Pending',
    this.whatsappRecipient = '',
    this.whatsappMessageId = '',
    this.whatsappSentAt,
    this.whatsappProvider = '',
    this.whatsappDeliveryMethod = '',
    this.whatsappApiStatusCode,
    this.whatsappApiResponse = '',
    this.whatsappError,
    this.whatsappFailureReason,
    this.whatsappProviderConfigured,
    this.whatsappManualFallbackUrl = '',
    this.whatsappDeliveryConfirmed = false,
    this.referralCode = '',
    this.referredPatientAccountDeleted = false,
    this.doctorAccountDeleted = false,
    this.referrerAccountDeleted = false,
    DateTime? referralDate,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : referralDate = referralDate ?? DateTime.now(),
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  factory PatientReferral.fromJson(Map<String, dynamic> json) {
    List<String> langs = ['English'];
    if (json['doctorLanguages'] is List) {
      langs = (json['doctorLanguages'] as List).map((e) => e.toString()).toList();
    } else if (json['doctor'] is Map && json['doctor']['languages'] is List) {
      langs = (json['doctor']['languages'] as List).map((e) => e.toString()).toList();
    }

    String docName = json['doctorName']?.toString() ??
        json['doctor_name']?.toString() ??
        (json['doctor'] is Map ? (json['doctor']['users']?['name'] ?? json['doctor']['name'])?.toString() : null) ??
        '';
    String firstNonEmpty(Iterable<dynamic> candidates) {
      for (final c in candidates) {
        final s = (c ?? '').toString().trim();
        if (s.isNotEmpty && s.toLowerCase() != 'null') return s;
      }
      return '';
    }

    final rawDoctorId = firstNonEmpty([
      json['receivingDoctorId'],
      json['receiving_doctor_id'],
      json['destinationDoctorId'],
      json['destination_doctor_id'],
      json['doctorId'],
      json['doctor_id'],
      json['assignedDoctorId'],
      json['assigned_doctor_id'],
      if (json['doctor'] is Map) json['doctor']['id'],
    ]);
    final rawClinicId = firstNonEmpty([
      json['destinationClinicId'],
      json['destination_clinic_id'],
      json['clinicId'],
      json['clinic_id'],
      if (json['clinic'] is Map) json['clinic']['id'],
    ]);
    final doctorDeletedFlag = json['doctorAccountDeleted'] == true ||
        json['doctor_account_deleted'] == true ||
        (json['doctorAccountStatus'] ?? json['doctor_account_status'] ?? '').toString().trim().toUpperCase() == 'DELETED';
    final patientDeletedFlag = json['referredPatientAccountDeleted'] == true ||
        json['referred_patient_account_deleted'] == true ||
        (json['referredPatientAccountStatus'] ?? json['referred_patient_account_status'] ?? '').toString().trim().toUpperCase() == 'DELETED';
    final referrerDeletedFlag = json['referrerAccountDeleted'] == true ||
        json['referrer_account_deleted'] == true ||
        (json['referrerAccountStatus'] ?? json['referrer_account_status'] ?? '').toString().trim().toUpperCase() == 'DELETED';

    if (docName.trim().isEmpty || (rawDoctorId.isEmpty && (docName == 'Doctor' || docName == 'Specialist'))) {
      docName = doctorDeletedFlag ? 'Account Deleted' : 'Any available specialist';
    } else if (docName.trim().toLowerCase() != 'account deleted') {
      if (!docName.trim().toLowerCase().startsWith('any ')) {
        final stripped = docName
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim()
            .replaceFirst(RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
            .trim();
        if (stripped.isNotEmpty) {
          docName = 'Dr. $stripped';
        }
      }
    }

    final rawReferrerName = (json['referrerName'] ??
            json['referrerPatientName'] ??
            json['referrer_name'] ??
            json['referrer_patient_name'] ??
            (json['referrer'] is Map ? json['referrer']['name'] : null) ??
            '')
        .toString()
        .trim();

    final rawReferrerPhone = (json['referrerPhone'] ??
            json['referrerPatientPhone'] ??
            json['referrer_phone'] ??
            json['referrer_patient_phone'] ??
            (json['referrer'] is Map ? json['referrer']['phone'] : null) ??
            '')
        .toString()
        .trim();

    final rawReferrerType = (json['referrerType'] ??
            json['referralSourceType'] ??
            json['referrer_type'] ??
            json['referral_source_type'] ??
            (json['referrer'] is Map ? json['referrer']['role'] : null) ??
            '')
        .toString()
        .trim();

    String resolvedReferrerType;
    final refTypeLower = rawReferrerType.toLowerCase();
    if (refTypeLower == 'doctor' || refTypeLower == 'dentist') {
      resolvedReferrerType = 'Doctor';
    } else if (refTypeLower == 'clinic' || refTypeLower == 'clinic_admin') {
      resolvedReferrerType = 'Clinic';
    } else if (refTypeLower == 'patient') {
      resolvedReferrerType = 'Patient';
    } else if (refTypeLower == 'other') {
      resolvedReferrerType = 'Other';
    } else if (rawReferrerName.toLowerCase().startsWith('dr.') ||
        rawReferrerName.toLowerCase().startsWith('dr ')) {
      resolvedReferrerType = 'Doctor';
    } else {
      resolvedReferrerType = 'Other';
    }

    String referrerName = rawReferrerName;
    if (referrerName.isEmpty || referrerName.toLowerCase() == 'patient referrer') {
      referrerName = 'Not Available';
    } else if (resolvedReferrerType == 'Doctor') {
      final strippedRef = referrerName
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim()
          .replaceFirst(RegExp(r'^(?:dr\.\s*|dr\s+)+', caseSensitive: false), '')
          .trim();
      if (strippedRef.isNotEmpty) {
        referrerName = 'Dr. $strippedRef';
      }
    }

    final clinic = json['doctorClinicName']?.toString() ??
        json['doctor_clinic_name']?.toString() ??
        (json['doctor'] is Map && json['doctor']['clinics'] is Map
            ? json['doctor']['clinics']['clinic_name']?.toString()
            : (json['doctor'] is Map ? json['doctor']['clinic_name']?.toString() : null)) ??
        '';

    final loc = json['doctorLocation']?.toString() ??
        json['doctor_location']?.toString() ??
        (json['doctor'] is Map && json['doctor']['clinics'] is Map
            ? json['doctor']['clinics']['location']?.toString()
            : (json['doctor'] is Map ? json['doctor']['clinic_address']?.toString() : '')) ??
        '';

    final phone = firstNonEmpty([
      json['doctorPhone'],
      json['doctor_phone'],
      json['receivingDoctorPhone'],
      json['receiving_doctor_phone'],
      json['doctorClinicPhone'],
      json['doctor_clinic_phone'],
      if (json['doctor'] is Map) json['doctor']['clinicPhone'],
      if (json['doctor'] is Map) json['doctor']['clinic_phone'],
      if (json['doctor'] is Map) json['doctor']['phone'],
      if (json['doctor'] is Map && json['doctor']['users'] is Map)
        json['doctor']['users']['phone'],
    ]);

    final resolvedDestClinicPhone = firstNonEmpty([
      json['destinationClinicPhone'],
      json['destination_clinic_phone'],
      json['clinicContactNumber'],
      json['clinic_contact_number'],
      json['clinicPhone'],
      json['clinic_phone'],
      if (json['clinic'] is Map) json['clinic']['phone'],
    ]);

    final rawComplaint = json['clinicalComplaint']?.toString() ?? json['clinical_complaint']?.toString() ?? '';
    final emailMatch = RegExp(r'(?:^|\n|\|\s*)Friend Email:\s*([^\s|,\n]+@[^\s|,\n]+)', caseSensitive: false)
        .firstMatch(rawComplaint);
    final extractedEmail = emailMatch?.group(1)?.trim() ?? '';
    final slotMatch = RegExp(
      r'(?:^|\n|\|\s*)Preferred Slot:\s*([0-9]{4}-[0-9]{2}-[0-9]{2})\s*@\s*([0-9]{1,2}:[0-9]{2}\s*(?:AM|PM))(?:\s*\(([^)]+)\))?',
      caseSensitive: false,
    ).firstMatch(rawComplaint);
    final extractedSlotDate = slotMatch?.group(1)?.trim() ?? '';
    final extractedSlotTime = slotMatch?.group(2)?.trim().toUpperCase() ?? '';
    final extractedSlotMode = slotMatch?.group(3)?.trim() ?? '';
    final cleanedComplaint = rawComplaint
        .replaceAll(RegExp(r'\s*\|\s*Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+', caseSensitive: false), '')
        .replaceAll(RegExp(r'(?:^|\n)Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+\s*', caseSensitive: false), '')
        .replaceAll(
          RegExp(
            r'\s*\|\s*Preferred Slot:\s*[0-9]{4}-[0-9]{2}-[0-9]{2}\s*@\s*[0-9]{1,2}:[0-9]{2}\s*(?:AM|PM)(?:\s*\([^)]+\))?',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'(?:^|\n)Preferred Slot:\s*[0-9]{4}-[0-9]{2}-[0-9]{2}\s*@\s*[0-9]{1,2}:[0-9]{2}\s*(?:AM|PM)(?:\s*\([^)]+\))?\s*',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final resolvedPrefDate = (json['preferredAppointmentDate'] ??
            json['preferredDate'] ??
            json['preferred_appointment_date'] ??
            json['preferred_date'] ??
            extractedSlotDate)
        .toString()
        .trim();
    final resolvedPrefTime = (json['preferredAppointmentTime'] ??
            json['preferredTime'] ??
            json['preferred_appointment_time'] ??
            json['preferred_time'] ??
            extractedSlotTime)
        .toString()
        .trim();
    final resolvedConsultMode = (json['consultationMode'] ??
            json['consultation_mode'] ??
            json['consultationType'] ??
            extractedSlotMode)
        .toString()
        .trim();
    final rawWaSummary = json['whatsappDeliverySummary'] ?? json['whatsapp_delivery_summary'];
    final parsedWaSummary = rawWaSummary is Map
        ? Map<String, dynamic>.from(rawWaSummary)
        : const <String, dynamic>{};
    final resolvedFriendEmail = (json['referredPatientEmail'] ??
            json['referred_patient_email'] ??
            json['friendEmail'] ??
            extractedEmail)
        .toString()
        .trim();
    final resolvedCode = (json['displayReferralId'] ??
            json['referralCode'] ??
            json['referral_code'] ??
            '')
        .toString()
        .trim();

    return PatientReferral(
      id: json['id']?.toString() ?? json['referralId']?.toString() ?? '',
      referrerPatientId: json['referrerPatientId']?.toString() ?? json['referrer_patient_id']?.toString() ?? json['referrerId']?.toString() ?? json['referrer_id']?.toString() ?? '',
      referrerPatientName: referrerName,
      referrerPatientPhone: rawReferrerPhone,
      referrerPatientEmail: (json['referrerEmail'] ?? json['referrerPatientEmail'] ?? (json['referrer'] is Map ? json['referrer']['email'] : '') ?? '').toString(),
      referrerType: resolvedReferrerType,
      referrerClinicName: (json['referrerClinicName'] ?? json['referrer_clinic_name'] ?? '').toString().trim(),
      referrerSpecialty: (json['referrerSpecialty'] ?? json['referrer_specialty'] ?? '').toString().trim(),
      destinationClinicName: (json['destinationClinicName'] ?? json['destination_clinic_name'] ?? clinic).toString().trim(),
      destinationClinicAddress: (json['destinationClinicAddress'] ?? json['destination_clinic_address'] ?? loc).toString().trim(),
      destinationClinicBuildingStreet: (json['destinationClinicBuildingStreet'] ?? json['destination_clinic_building_street'] ?? '').toString().trim(),
      destinationClinicAreaLocality: (json['destinationClinicAreaLocality'] ?? json['destination_clinic_area_locality'] ?? '').toString().trim(),
      destinationClinicCity: (json['destinationClinicCity'] ?? json['destination_clinic_city'] ?? json['doctorCity'] ?? json['doctor_city'] ?? '').toString().trim(),
      destinationClinicDistrict: (json['destinationClinicDistrict'] ?? json['destination_clinic_district'] ?? '').toString().trim(),
      destinationClinicState: (json['destinationClinicState'] ?? json['destination_clinic_state'] ?? '').toString().trim(),
      destinationClinicPincode: (json['destinationClinicPincode'] ?? json['destination_clinic_pincode'] ?? json['doctorPincode'] ?? json['doctor_pincode'] ?? '').toString().trim(),
      destinationClinicCountry: (json['destinationClinicCountry'] ?? json['destination_clinic_country'] ?? 'India').toString().trim(),
      destinationClinicLatitude: json['destinationClinicLatitude'] != null
          ? double.tryParse(json['destinationClinicLatitude'].toString())
          : (json['destination_clinic_latitude'] != null ? double.tryParse(json['destination_clinic_latitude'].toString()) : null),
      destinationClinicLongitude: json['destinationClinicLongitude'] != null
          ? double.tryParse(json['destinationClinicLongitude'].toString())
          : (json['destination_clinic_longitude'] != null ? double.tryParse(json['destination_clinic_longitude'].toString()) : null),
      destinationClinicPlaceId: (json['destinationClinicPlaceId'] ?? json['destination_clinic_place_id'] ?? '').toString().trim(),
      destinationClinicMapsUrl: (json['destinationClinicMapsUrl'] ?? json['destination_clinic_maps_url'] ?? '').toString().trim(),
      destinationClinicPhone: resolvedDestClinicPhone,

      referredPatientId: json['referredPatientId']?.toString() ?? json['referred_patient_id']?.toString() ?? json['referredUserId']?.toString() ?? json['referred_user_id']?.toString(),
      referredPatientName: () {
        final nested = json['referred_patient'] is Map
            ? (json['referred_patient'] as Map)['name']
            : null;
        for (final candidate in [
          nested,
          json['referredPatientName'],
          json['referred_patient_name'],
          json['referredUserName'],
          json['referred_user_name'],
        ]) {
          final s = (candidate ?? '').toString().trim();
          final lower = s.toLowerCase();
          if (s.isNotEmpty &&
              lower != 'patient' &&
              lower != 'referred patient' &&
              lower != 'null' &&
              !RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27,}$').hasMatch(s)) {
            return s;
          }
        }
        return 'Referred Patient';
      }(),
      referredPatientMobile: json['referredPatientMobile']?.toString() ?? json['referred_patient_mobile']?.toString() ?? json['referredUserPhone']?.toString() ?? '',
      referredPatientEmail: resolvedFriendEmail,
      referredPatientAge: json['referredPatientAge']?.toString() ?? json['referred_patient_age']?.toString() ?? '',
      referredPatientGender: json['referredPatientGender']?.toString() ?? json['referred_patient_gender']?.toString() ?? '',
      referredPatientCity: json['referredPatientCity']?.toString() ?? json['referred_patient_city']?.toString() ?? '',
      referredPatientState: json['referredPatientState']?.toString() ?? json['patientState']?.toString() ?? json['referred_patient_state']?.toString() ?? '',
      referredPatientDistrict: json['referredPatientDistrict']?.toString() ?? json['patientDistrict']?.toString() ?? json['referred_patient_district']?.toString() ?? '',
      patientDistrictId: (json['patientDistrictId'] ?? json['referredPatientDistrictId'] ?? json['referred_patient_district_id'])?.toString(),
      districtIdentificationStatus: json['districtIdentificationStatus']?.toString() ?? 'UNVERIFIED',
      referredPatientPincode: json['referredPatientPincode']?.toString() ?? json['referred_patient_pincode']?.toString() ?? '',
      referredPatientLocation: json['referredPatientLocation']?.toString() ?? json['referred_patient_location']?.toString() ?? '',
      referredPatientLanguages: parsePatientLanguages(
        json['referredPatientLanguages'] ??
            json['referred_patient_languages'] ??
            json['patientLanguages'] ??
            json['patient_languages'],
        preferredFallback: json['referredPatientPreferredLanguage'] ??
            json['referred_patient_preferred_language'] ??
            json['patientPreferredLanguage'] ??
            json['patient_preferred_language'],
      ),

      requiredSpecialist: json['requiredSpecialist']?.toString() ?? json['required_specialist']?.toString() ?? '',
      clinicalComplaint: cleanedComplaint,
      referralReason: (json['referralReason'] ?? json['referral_reason'] ?? cleanedComplaint).toString().trim(),
      notes: (json['notes'] ?? json['additionalNotes'] ?? '').toString().trim(),
      preferredAppointmentDate: resolvedPrefDate,
      preferredAppointmentTime: resolvedPrefTime,
      consultationMode: resolvedConsultMode,
      appointmentId: (json['appointmentId'] ?? json['appointment_id'])?.toString(),
      appointmentStatus: (json['appointmentStatus'] ?? json['appointment_status'] ?? '').toString().trim(),
      appointmentDate: (json['appointmentDate'] ?? json['appointment_date'] ?? resolvedPrefDate).toString().trim(),
      appointmentTime: (json['appointmentTime'] ?? json['appointment_time'] ?? resolvedPrefTime).toString().trim(),
      appointmentConsultationMode: (json['appointmentConsultationMode'] ?? json['appointment_consultation_mode'] ?? resolvedConsultMode).toString().trim(),
      acceptedByDoctorId: (json['acceptedByDoctorId'] ?? json['accepted_by_doctor_id'])?.toString(),
      acceptedByDoctorName: (json['acceptedByDoctorName'] ?? json['accepted_by_doctor_name'] ?? '').toString().trim(),
      patientNotificationStatus: (json['patientNotificationStatus'] ?? json['patient_notification_status'] ?? '').toString().trim(),
      acceptedWhatsAppPreview: (json['acceptedWhatsAppPreview'] ?? json['accepted_whatsapp_preview'] ?? '').toString().trim(),
      whatsappDeliverySummary: parsedWaSummary,
      direction: (json['direction'] ?? '').toString().trim().toLowerCase(),
      destinationType: (json['destinationType'] ?? json['destination_type'] ?? (rawDoctorId.isNotEmpty ? 'doctor' : 'clinic')).toString().trim().toLowerCase(),
      referringClinicId: (json['referringClinicId'] ?? json['referring_clinic_id'] ?? '').toString().trim(),

      doctorId: rawDoctorId,
      clinicId: rawClinicId,
      doctorName: docName,
      doctorSpecialty: json['doctorSpecialty']?.toString() ?? json['doctor_specialty']?.toString() ?? (json['doctor'] is Map ? (json['doctor']['speciality'] ?? json['doctor']['specialty'])?.toString() : null) ?? '',
      doctorClinicName: clinic,
      doctorCity: json['doctorCity']?.toString() ?? json['doctor_city']?.toString() ?? (json['doctor'] is Map ? json['doctor']['city']?.toString() : '') ?? '',
      doctorPincode: json['doctorPincode']?.toString() ?? json['doctor_pincode']?.toString() ?? (json['doctor'] is Map ? json['doctor']['pincode']?.toString() : '') ?? '',
      doctorLocation: loc,
      doctorPhone: phone,
      doctorLanguages: langs,

      status: json['status']?.toString() ?? json['referralStatus']?.toString() ?? 'Pending',
      rejectionReason: json['rejectionReason']?.toString() ?? json['rejection_reason']?.toString(),
      whatsappStatus: json['whatsappStatus']?.toString() ?? json['whatsapp_status']?.toString() ?? 'Pending',
      whatsappRecipient: (json['whatsappRecipient'] ?? json['whatsapp_recipient'] ?? json['referredPatientMobile'] ?? json['referred_patient_mobile'] ?? '').toString().trim(),
      whatsappMessageId: (json['whatsappMessageId'] ?? json['whatsapp_message_id'] ?? '').toString().trim(),
      whatsappSentAt: json['whatsappSentAt'] != null
          ? DateTime.tryParse(json['whatsappSentAt'].toString())
          : (json['whatsapp_sent_at'] != null ? DateTime.tryParse(json['whatsapp_sent_at'].toString()) : null),
      whatsappProvider: (json['whatsappProvider'] ?? json['whatsapp_provider'] ?? '').toString().trim(),
      whatsappDeliveryMethod: (json['whatsappDeliveryMethod'] ?? json['whatsapp_delivery_method'] ?? '').toString().trim(),
      whatsappApiStatusCode: json['whatsappApiStatusCode'] != null
          ? int.tryParse(json['whatsappApiStatusCode'].toString())
          : (json['whatsapp_api_status_code'] != null ? int.tryParse(json['whatsapp_api_status_code'].toString()) : null),
      whatsappApiResponse: (json['whatsappApiResponse'] ?? json['whatsapp_api_response'] ?? '').toString().trim(),
      whatsappError: json['whatsappError']?.toString() ?? json['whatsapp_error']?.toString(),
      whatsappFailureReason: json['whatsappFailureReason']?.toString() ?? json['whatsapp_failure_reason']?.toString() ?? json['whatsappError']?.toString() ?? json['whatsapp_error']?.toString(),
      whatsappProviderConfigured: json['whatsappProviderConfigured'] is bool
          ? json['whatsappProviderConfigured'] as bool
          : null,
      whatsappManualFallbackUrl: (json['whatsappManualFallbackUrl'] ?? json['whatsapp_manual_fallback_url'] ?? '').toString().trim(),
      whatsappDeliveryConfirmed: json['whatsappDeliveryConfirmed'] == true ||
          (json['whatsappStatus'] ?? json['whatsapp_status'] ?? '').toString().trim().toLowerCase() == 'delivered',
      referralCode: resolvedCode,
      referredPatientAccountDeleted: patientDeletedFlag,
      doctorAccountDeleted: doctorDeletedFlag,
      referrerAccountDeleted: referrerDeletedFlag,
      referralDate: json['referralDate'] != null
          ? DateTime.tryParse(json['referralDate'].toString()) ?? DateTime.now()
          : (json['referral_date'] != null ? DateTime.tryParse(json['referral_date'].toString()) ?? DateTime.now() : DateTime.now()),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : (json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) ?? DateTime.now() : DateTime.now()),
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime.now()
          : (json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) ?? DateTime.now() : DateTime.now()),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'referrer_patient_id': referrerPatientId,
      'referrer_patient_name': referrerPatientName,
      'referrer_patient_phone': referrerPatientPhone,
      'referrer_type': referrerType,
      'referral_source_type': referrerType,
      'referrer_clinic_name': referrerClinicName,
      'referrer_specialty': referrerSpecialty,
      'destination_clinic_name': destinationClinicName,
      'destination_clinic_address': destinationClinicAddress,
      'destination_clinic_building_street': destinationClinicBuildingStreet,
      'destination_clinic_area_locality': destinationClinicAreaLocality,
      'destination_clinic_city': destinationClinicCity,
      'destination_clinic_district': destinationClinicDistrict,
      'destination_clinic_state': destinationClinicState,
      'destination_clinic_pincode': destinationClinicPincode,
      'destination_clinic_country': destinationClinicCountry,
      if (destinationClinicLatitude != null) 'destination_clinic_latitude': destinationClinicLatitude,
      if (destinationClinicLongitude != null) 'destination_clinic_longitude': destinationClinicLongitude,
      if (destinationClinicPlaceId.isNotEmpty) 'destination_clinic_place_id': destinationClinicPlaceId,
      if (destinationClinicMapsUrl.isNotEmpty) 'destination_clinic_maps_url': destinationClinicMapsUrl,
      'destination_clinic_phone': destinationClinicPhone,
      'referred_patient_id': referredPatientId,
      'referred_patient_name': referredPatientName,
      'referred_patient_mobile': referredPatientMobile,
      'referred_patient_age': referredPatientAge,
      'referred_patient_gender': referredPatientGender,
      'referred_patient_city': referredPatientCity,
      'referred_patient_state': referredPatientState,
      'referred_patient_district': referredPatientDistrict,
      if (patientDistrictId != null) 'patientDistrictId': patientDistrictId,
      'districtIdentificationStatus': districtIdentificationStatus,
      'referred_patient_pincode': referredPatientPincode,
      'referred_patient_location': referredPatientLocation,
      'referred_patient_languages': referredPatientLanguages,
      'referred_patient_preferred_language': cleanReferredPatientLanguages.join(', '),
      'required_specialist': requiredSpecialist,
      'clinical_complaint': clinicalComplaint,
      if (preferredAppointmentDate.isNotEmpty) 'preferredAppointmentDate': preferredAppointmentDate,
      if (preferredAppointmentTime.isNotEmpty) 'preferredAppointmentTime': preferredAppointmentTime,
      if (consultationMode.isNotEmpty) 'consultationMode': consultationMode,
      if (appointmentId != null && appointmentId!.isNotEmpty) 'appointmentId': appointmentId,
      if (appointmentStatus.isNotEmpty) 'appointmentStatus': appointmentStatus,
      if (appointmentDate.isNotEmpty) 'appointmentDate': appointmentDate,
      if (appointmentTime.isNotEmpty) 'appointmentTime': appointmentTime,
      if (appointmentConsultationMode.isNotEmpty) 'appointmentConsultationMode': appointmentConsultationMode,
      if (acceptedByDoctorId != null && acceptedByDoctorId!.isNotEmpty) 'acceptedByDoctorId': acceptedByDoctorId,
      if (acceptedByDoctorName.isNotEmpty) 'acceptedByDoctorName': acceptedByDoctorName,
      if (patientNotificationStatus.isNotEmpty) 'patientNotificationStatus': patientNotificationStatus,
      if (acceptedWhatsAppPreview.isNotEmpty) 'acceptedWhatsAppPreview': acceptedWhatsAppPreview,
      if (whatsappDeliverySummary.isNotEmpty) 'whatsappDeliverySummary': whatsappDeliverySummary,
      if (direction.isNotEmpty) 'direction': direction,
      if (destinationType.isNotEmpty) 'destinationType': destinationType,
      if (referringClinicId.isNotEmpty) 'referringClinicId': referringClinicId,
      'doctor_id': doctorId,
      if (clinicId.isNotEmpty) 'clinic_id': clinicId,
      'doctor_name': doctorName,
      'doctor_clinic_name': doctorClinicName,
      'doctor_city': doctorCity,
      'doctor_pincode': doctorPincode,
      'doctor_location': doctorLocation,
      'doctor_phone': doctorPhone,
      'status': status,
      'rejection_reason': rejectionReason,
      'whatsapp_status': whatsappStatus,
      if (whatsappRecipient.isNotEmpty) 'whatsapp_recipient': whatsappRecipient,
      if (whatsappMessageId.isNotEmpty) 'whatsapp_message_id': whatsappMessageId,
      if (whatsappSentAt != null) 'whatsapp_sent_at': whatsappSentAt!.toIso8601String(),
      if (whatsappProvider.isNotEmpty) 'whatsapp_provider': whatsappProvider,
      if (whatsappError != null) 'whatsapp_error': whatsappError,
      'whatsapp_delivery_confirmed': whatsappDeliveryConfirmed,
      'referredPatientAccountDeleted': referredPatientAccountDeleted,
      'doctorAccountDeleted': doctorAccountDeleted,
      'referrerAccountDeleted': referrerAccountDeleted,
      'referral_date': referralDate.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

class ReferralItem {
  final String id;
  final String referrerId;
  final String referrerName;
  final String referrerPhone;
  final String referrerEmail;
  final String referredUserId;
  final String referredUserName;
  final String referredUserPhone;
  final String referredUserEmail;
  final String referralCode;
  final String status;
  final String registrationStatus;
  final String consultationStatus;
  final String? assignedDoctorName;
  final String? assignedClinicName;
  final DateTime createdAt;

  ReferralItem({
    required this.id,
    required this.referrerId,
    this.referrerName = '',
    this.referrerPhone = '',
    this.referrerEmail = '',
    required this.referredUserId,
    this.referredUserName = 'Registered Friend',
    this.referredUserPhone = '',
    this.referredUserEmail = '',
    required this.referralCode,
    this.status = 'REGISTERED',
    this.registrationStatus = 'Verified Account',
    this.consultationStatus = 'Pending Booking',
    this.assignedDoctorName,
    this.assignedClinicName,
    required this.createdAt,
  });

  factory ReferralItem.fromJson(Map<String, dynamic> json) {
    return ReferralItem(
      id: json['id']?.toString() ?? '',
      referrerId: json['referrerId']?.toString() ?? json['referrer_id']?.toString() ?? json['referrer_patient_id']?.toString() ?? '',
      referrerName: json['referrerName']?.toString() ?? json['referrerPatientName']?.toString() ?? '',
      referrerPhone: json['referrerPhone']?.toString() ?? json['referrerPatientPhone']?.toString() ?? '',
      referrerEmail: json['referrerEmail']?.toString() ?? json['referrerPatientEmail']?.toString() ?? '',
      referredUserId: json['referredUserId']?.toString() ?? json['referred_user_id']?.toString() ?? json['referred_patient_id']?.toString() ?? '',
      referredUserName: json['referredUserName']?.toString() ?? json['referredPatientName']?.toString() ?? 'Registered Friend',
      referredUserPhone: json['referredUserPhone']?.toString() ?? json['referredPatientMobile']?.toString() ?? '',
      referredUserEmail: json['referredUserEmail']?.toString() ?? '',
      referralCode: json['referralCode']?.toString() ?? json['referral_code']?.toString() ?? '',
      status: json['status']?.toString() ?? 'REGISTERED',
      registrationStatus: json['registrationStatus']?.toString() ?? 'Verified Account',
      consultationStatus: json['consultationStatus']?.toString() ?? 'Pending Booking',
      assignedDoctorName: json['assignedDoctorName']?.toString() ?? json['doctorName']?.toString(),
      assignedClinicName: json['assignedClinicName']?.toString() ?? json['doctorClinicName']?.toString(),
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
    );
  }
}

class ReferralStats {
  final int totalReferred;
  final int registered;
  final int consultationBooked;
  final int consultationsCompleted;

  ReferralStats({
    this.totalReferred = 0,
    this.registered = 0,
    this.consultationBooked = 0,
    this.consultationsCompleted = 0,
  });

  factory ReferralStats.fromJson(Map<String, dynamic> json) {
    return ReferralStats(
      totalReferred: int.tryParse(json['totalReferred']?.toString() ?? '0') ?? 0,
      registered: int.tryParse(json['registered']?.toString() ?? '0') ?? 0,
      consultationBooked: int.tryParse(json['consultationBooked']?.toString() ?? '0') ?? 0,
      consultationsCompleted: int.tryParse(json['consultationsCompleted']?.toString() ?? '0') ?? 0,
    );
  }
}

class TopReferrer {
  final String referrerId;
  final String name;
  final String email;
  final String phone;
  final String referralCode;
  final int totalReferrals;
  final int completedConsultations;

  TopReferrer({
    required this.referrerId,
    required this.name,
    this.email = '',
    this.phone = '',
    required this.referralCode,
    this.totalReferrals = 0,
    this.completedConsultations = 0,
  });

  factory TopReferrer.fromJson(Map<String, dynamic> json) {
    return TopReferrer(
      referrerId: json['referrerId']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Active Patient',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      referralCode: json['referralCode']?.toString() ?? '',
      totalReferrals: int.tryParse(json['totalReferrals']?.toString() ?? '0') ?? 0,
      completedConsultations: int.tryParse(json['completedConsultations']?.toString() ?? '0') ?? 0,
    );
  }
}

class AdminReferralAnalytics {
  final int totalReferrals;
  final int totalRegistered;
  final int totalConsultations;
  final String conversionRateRegistration;
  final String conversionRateConsultation;
  final List<TopReferrer> topReferringPatients;

  AdminReferralAnalytics({
    this.totalReferrals = 0,
    this.totalRegistered = 0,
    this.totalConsultations = 0,
    this.conversionRateRegistration = '100.0%',
    this.conversionRateConsultation = '0.0%',
    this.topReferringPatients = const [],
  });

  factory AdminReferralAnalytics.fromJson(Map<String, dynamic> json) {
    final list = json['topReferringPatients'] as List<dynamic>? ?? [];
    return AdminReferralAnalytics(
      totalReferrals: int.tryParse(json['totalReferrals']?.toString() ?? '0') ?? 0,
      totalRegistered: int.tryParse(json['totalRegistered']?.toString() ?? '0') ?? 0,
      totalConsultations: int.tryParse(json['totalConsultations']?.toString() ?? '0') ?? 0,
      conversionRateRegistration: json['conversionRateRegistration']?.toString() ?? '100.0%',
      conversionRateConsultation: json['conversionRateConsultation']?.toString() ?? '0.0%',
      topReferringPatients: list.map((item) => TopReferrer.fromJson(item as Map<String, dynamic>)).toList(),
    );
  }
}
