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
  final String destinationClinicAddress;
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

  final String requiredSpecialist;
  final String clinicalComplaint;
  final String referralReason;
  final String notes;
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
  final String whatsappStatus; // 'Pending' | 'Sent' | 'Failed'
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

  bool get hasCallableReferrerPhone =>
      referrerPatientPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

  bool get hasCallablePatientPhone =>
      referredPatientMobile.replaceAll(RegExp(r'\D'), '').length >= 7;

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
    this.destinationClinicAddress = '',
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
    required this.requiredSpecialist,
    required this.clinicalComplaint,
    this.referralReason = '',
    this.notes = '',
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
    final rawDoctorId = json['doctorId']?.toString() ?? json['doctor_id']?.toString() ?? json['assigned_doctor_id']?.toString() ?? '';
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
      while (docName.toLowerCase().startsWith('dr. dr.') ||
          docName.toLowerCase().startsWith('dr. dr ') ||
          docName.toLowerCase().startsWith('dr dr ')) {
        docName = docName.substring(3).trim();
        if (docName.startsWith('.')) docName = docName.substring(1).trim();
      }
      if (!docName.toLowerCase().startsWith('any ') &&
          !docName.startsWith('Dr.') &&
          !docName.startsWith('Dr ')) {
        docName = 'Dr. $docName';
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
    } else if (resolvedReferrerType == 'Doctor' &&
        !referrerName.toLowerCase().startsWith('dr.') &&
        !referrerName.toLowerCase().startsWith('dr ')) {
      referrerName = 'Dr. $referrerName';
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

    final phone = json['doctorPhone']?.toString() ??
        json['doctor_phone']?.toString() ??
        (json['doctor'] is Map && json['doctor']['users'] is Map
            ? json['doctor']['users']['phone']?.toString()
            : (json['doctor'] is Map ? json['doctor']['phone']?.toString() : '')) ??
        '';

    final rawComplaint = json['clinicalComplaint']?.toString() ?? json['clinical_complaint']?.toString() ?? '';
    final emailMatch = RegExp(r'(?:^|\n|\|\s*)Friend Email:\s*([^\s|,\n]+@[^\s|,\n]+)', caseSensitive: false)
        .firstMatch(rawComplaint);
    final extractedEmail = emailMatch?.group(1)?.trim() ?? '';
    final cleanedComplaint = rawComplaint
        .replaceAll(RegExp(r'\s*\|\s*Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+', caseSensitive: false), '')
        .replaceAll(RegExp(r'(?:^|\n)Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+\s*', caseSensitive: false), '')
        .trim();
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
      destinationClinicAddress: (json['destinationClinicAddress'] ?? json['destination_clinic_address'] ?? loc).toString().trim(),
      destinationClinicPhone: (json['destinationClinicPhone'] ?? json['destination_clinic_phone'] ?? '').toString().trim(),

      referredPatientId: json['referredPatientId']?.toString() ?? json['referred_patient_id']?.toString() ?? json['referredUserId']?.toString() ?? json['referred_user_id']?.toString(),
      referredPatientName: json['referredPatientName']?.toString() ?? json['referred_patient_name']?.toString() ?? json['referredUserName']?.toString() ?? 'Referred Patient',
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

      requiredSpecialist: json['requiredSpecialist']?.toString() ?? json['required_specialist']?.toString() ?? 'General Dentistry',
      clinicalComplaint: cleanedComplaint,
      referralReason: (json['referralReason'] ?? json['referral_reason'] ?? cleanedComplaint).toString().trim(),
      notes: (json['notes'] ?? json['additionalNotes'] ?? '').toString().trim(),
      direction: (json['direction'] ?? '').toString().trim().toLowerCase(),
      destinationType: (json['destinationType'] ?? json['destination_type'] ?? (rawDoctorId.isNotEmpty ? 'doctor' : 'clinic')).toString().trim().toLowerCase(),
      referringClinicId: (json['referringClinicId'] ?? json['referring_clinic_id'] ?? '').toString().trim(),

      doctorId: json['doctorId']?.toString() ?? json['doctor_id']?.toString() ?? json['assigned_doctor_id']?.toString() ?? '',
      clinicId: json['clinicId']?.toString() ?? json['clinic_id']?.toString() ?? '',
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
      'destination_clinic_address': destinationClinicAddress,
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
      'required_specialist': requiredSpecialist,
      'clinical_complaint': clinicalComplaint,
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
