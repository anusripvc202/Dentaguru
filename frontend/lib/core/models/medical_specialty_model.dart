import 'package:flutter/material.dart';

class MedicalSpecialtyModel {
  final String id;
  final String code;
  final String name;
  final String department;
  final String description;
  final String iconName;
  final String defaultQualifications;
  final List<String> consultationTypes;
  final List<String> subSpecialties;
  final bool isActive;
  final int displayOrder;

  const MedicalSpecialtyModel({
    required this.id,
    required this.code,
    required this.name,
    required this.department,
    required this.description,
    this.iconName = 'medical_services',
    this.defaultQualifications = 'MBBS, MD',
    this.consultationTypes = const ['General Consultation'],
    this.subSpecialties = const [],
    this.isActive = true,
    this.displayOrder = 100,
  });

  MedicalSpecialtyModel copyWith({
    String? id,
    String? code,
    String? name,
    String? department,
    String? description,
    String? iconName,
    String? defaultQualifications,
    List<String>? consultationTypes,
    List<String>? subSpecialties,
    bool? isActive,
    int? displayOrder,
  }) {
    return MedicalSpecialtyModel(
      id: id ?? this.id,
      code: code ?? this.code,
      name: name ?? this.name,
      department: department ?? this.department,
      description: description ?? this.description,
      iconName: iconName ?? this.iconName,
      defaultQualifications: defaultQualifications ?? this.defaultQualifications,
      consultationTypes: consultationTypes ?? this.consultationTypes,
      subSpecialties: subSpecialties ?? this.subSpecialties,
      isActive: isActive ?? this.isActive,
      displayOrder: displayOrder ?? this.displayOrder,
    );
  }

  IconData get iconData {
    switch (code.toUpperCase()) {
      case 'GEN_MED':
        return Icons.medical_services_rounded;
      case 'CARDIO':
        return Icons.monitor_heart_rounded;
      case 'DERM':
        return Icons.face_retouching_natural_rounded;
      case 'NEURO':
        return Icons.psychology_rounded;
      case 'ORTHO':
        return Icons.accessibility_new_rounded;
      case 'PEDIA':
        return Icons.child_care_rounded;
      case 'GYNEC':
        return Icons.pregnant_woman_rounded;
      case 'ENT':
        return Icons.hearing_rounded;
      case 'OPHTHAL':
        return Icons.visibility_rounded;
      case 'ONCO':
        return Icons.biotech_rounded;
      case 'URO':
        return Icons.water_drop_rounded;
      case 'PSYCH':
        return Icons.self_improvement_rounded;
      case 'GASTRO':
        return Icons.medication_liquid_rounded;
      case 'PULMO':
        return Icons.air_rounded;
      case 'PHYSIO':
        return Icons.directions_run_rounded;
      case 'ENDO':
        return Icons.bloodtype_rounded;
      case 'DENTAL':
        return Icons.health_and_safety_rounded;
      default:
        return Icons.local_hospital_rounded;
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'department': department,
        'description': description,
        'icon': iconName,
        'default_qualifications': defaultQualifications,
        'consultation_types': consultationTypes,
        'sub_specialties': subSpecialties,
        'is_active': isActive,
        'display_order': displayOrder,
      };

  factory MedicalSpecialtyModel.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] ?? '').toString().trim();
    final code = (json['code'] ??
            name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '_'))
        .toString()
        .trim();

    List<String> parseStringList(dynamic raw) {
      if (raw is List) {
        return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
      }
      if (raw is String && raw.trim().isNotEmpty) {
        return raw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      }
      return [];
    }

    final parsedConsultations = parseStringList(
      json['consultation_types'] ?? json['consultationTypes'],
    );
    final parsedSubs = parseStringList(
      json['sub_specialties'] ?? json['subSpecialties'],
    );

    return MedicalSpecialtyModel(
      id: (json['id'] ?? 'spec-${code.toLowerCase()}').toString(),
      code: code,
      name: name,
      department: (json['department'] ?? 'Department of $name').toString(),
      description: (json['description'] ?? '$name clinical care & consultations.').toString(),
      iconName: (json['icon'] ?? json['iconName'] ?? 'medical_services').toString(),
      defaultQualifications: (json['default_qualifications'] ??
              json['defaultQualifications'] ??
              getDefaultQualificationForSpecialty(name))
          .toString(),
      consultationTypes: parsedConsultations.isNotEmpty
          ? parsedConsultations
          : ['General Consultation', '$name Specialist Consultation', 'Follow-up Visit'],
      subSpecialties: parsedSubs,
      isActive: json['is_active'] != null
          ? json['is_active'] == true
          : (json['isActive'] != null ? json['isActive'] == true : true),
      displayOrder: int.tryParse((json['display_order'] ?? json['displayOrder'] ?? 100).toString()) ?? 100,
    );
  }

  /// Core initial specializations required across DentaGuru multi-specialty search.
  /// Additional specializations added via Admin Masterdata are dynamically merged after these.
  static const List<String> coreInitialSpecialties = [
    'Neurology',
    'Cardiology',
    'General Physician / MBBS',
    'Dentistry',
  ];

  static const List<String> _dentalKeywords = [
    'dentistry',
    'general dentistry',
    'general dentist',
    'dentist',
    'orthodontics',
    'orthodontist',
    'endodontics',
    'endodontist',
    'periodontics',
    'periodontist',
    'prosthodontics',
    'prosthodontist',
    'pediatric dentistry',
    'pedodontist',
    'pedodontics',
    'cosmetic dentistry',
    'oral surgery',
    'oral surgeon',
    'oral & maxillofacial surgery',
    'maxillofacial',
    'dental',
    'root canal',
    'tooth',
    'implantology',
  ];

  static const Map<String, List<String>> _canonicalSpecialtyGroups = {
    'NEURO': [
      'neurology',
      'neurologist',
      'neurosciences',
      'stroke medicine',
      'epileptology',
    ],
    'CARDIO': [
      'cardiology',
      'cardiologist',
      'interventional cardiology',
      'electrophysiology',
      'cardiovascular',
    ],
    'GEN_MED': [
      'general physician / mbbs',
      'general physician',
      'general medicine',
      'internal medicine',
      'family medicine',
      'mbbs physician',
      'primary care physician',
      'mbbs',
    ],
    'ORTHO': [
      'orthopedics',
      'orthopaedics',
      'orthopedist',
      'orthopaedic surgeon',
      'orthopedic surgeon',
      'joint replacement',
      'spine surgery',
      'sports medicine',
    ],
    'DERM': [
      'dermatology',
      'dermatologist',
      'clinical dermatology',
      'cosmetology',
      'trichology',
      'venereology',
    ],
    'PEDIA': [
      'pediatrics',
      'paediatrics',
      'pediatrician',
      'neonatology',
      'pediatric critical care',
    ],
    'GYNEC': [
      'gynecology',
      'gynaecology',
      'gynecologist',
      'obstetrics',
      'obstetrics & gynecology',
      'obgyn',
      'fetal medicine',
      'reproductive medicine',
    ],
    'ENT': [
      'ent',
      'otorhinolaryngology',
      'otolaryngology',
      'ear, nose & throat',
      'ear nose throat',
      'otology',
      'rhinology',
      'laryngology',
    ],
    'OPHTHAL': [
      'ophthalmology',
      'ophthalmologist',
      'retina',
      'cornea',
      'glaucoma',
    ],
    'ONCO': [
      'oncology',
      'oncologist',
      'medical oncology',
      'surgical oncology',
      'radiation oncology',
    ],
    'URO': [
      'urology',
      'urologist',
      'endourology',
      'andrology',
      'uro-oncology',
    ],
    'PSYCH': [
      'psychiatry',
      'psychiatrist',
      'adult psychiatry',
      'child & adolescent psychiatry',
    ],
    'GASTRO': [
      'gastroenterology',
      'gastroenterologist',
      'hepatology',
      'therapeutic endoscopy',
    ],
    'PULMO': [
      'pulmonology',
      'pulmonologist',
      'pulmonary medicine',
      'respiratory medicine',
      'interventional pulmonology',
      'sleep medicine',
    ],
    'PHYSIO': [
      'physiotherapist',
      'physiotherapy',
      'physical therapy',
      'sports physiotherapy',
      'neuro rehabilitation',
      'rehabilitation',
    ],
    'ENDO': [
      'endocrinology',
      'endocrinologist',
      'diabetology',
      'thyroid & metabolic medicine',
    ],
    'GEN_SURG': [
      'general surgery',
      'general surgeon',
      'laparoscopic surgery',
      'surgical',
    ],
    'NEPHRO': [
      'nephrology',
      'nephrologist',
      'kidney',
      'renal',
    ],
    'RHEUM': [
      'rheumatology',
      'rheumatologist',
      'clinical immunology',
    ],
    'HEMATO': [
      'hematology',
      'haematology',
      'hematologist',
    ],
    'PLASTIC': [
      'plastic & reconstructive surgery',
      'plastic surgery',
      'reconstructive surgery',
      'plastic surgeon',
    ],
    'NUTRITION': [
      'nutrition & dietetics',
      'dietitian',
      'dietetics',
      'clinical nutrition',
      'nutritionist',
    ],
  };

  /// Dental sub-specialties selectable alongside medical specialties in Doctor Registration & Profile.
  static const List<String> registrationDentalSubSpecialties = <String>[
    'Endodontics',
    'General Dentistry',
    'Oral & Maxillofacial Surgery',
    'Orthodontics',
    'Pediatric Dentistry',
    'Periodontics',
    'Prosthodontics',
  ];

  /// Case-insensitive A–Z comparator for specialty names/labels.
  static int compareAlphabetical(String a, String b) =>
      a.trim().toLowerCase().compareTo(b.trim().toLowerCase());

  /// Deduplicates (case-insensitively) and sorts any list of specialty strings
  /// in ascending A–Z order, optionally pinning a leading label like 'All'.
  static List<String> sortSpecialtiesAlphabetically(
    Iterable<String> items, {
    String? pinFirst,
    String Function(String)? sortKeyBuilder,
  }) {
    final seen = <String>{};
    final list = <String>[];
    String? pinnedValue;

    for (final raw in items) {
      final clean = raw.trim();
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (pinFirst != null && lower == pinFirst.trim().toLowerCase()) {
        pinnedValue ??= pinFirst.trim();
        continue;
      }
      if (seen.add(lower)) {
        list.add(clean);
      }
    }

    list.sort((a, b) {
      final ka = (sortKeyBuilder != null ? sortKeyBuilder(a) : a).trim().toLowerCase();
      final kb = (sortKeyBuilder != null ? sortKeyBuilder(b) : b).trim().toLowerCase();
      final cmp = ka.compareTo(kb);
      return cmp != 0 ? cmp : compareAlphabetical(a, b);
    });

    if (pinnedValue != null) {
      return <String>[pinnedValue, ...list];
    }
    return list;
  }

  /// Builds the unified, deduplicated, case-insensitive A–Z doctor specialty list
  /// shared across Doctor Registration, Edit Doctor Profile, Clinic, and Admin forms.
  static List<String> buildCanonicalDoctorSpecialties({
    Iterable<String> activeSpecialtyNames = const [],
    Iterable<String> extraSpecialties = const [],
    String Function(String)? sortKeyBuilder,
  }) {
    return sortSpecialtiesAlphabetically(
      <String>[
        ...registrationDentalSubSpecialties,
        ...defaultSpecialties.where((s) => s.isActive).map((s) => s.name),
        ...activeSpecialtyNames,
        ...extraSpecialties,
      ],
      sortKeyBuilder: sortKeyBuilder,
    );
  }

  static bool isDentalSpecialty(String specialty) {
    final s = specialty.trim().toLowerCase();
    if (s.isEmpty) return false;
    return _dentalKeywords.any((k) => s == k || s.contains(k));
  }

  static String? _resolveCanonicalGroup(String text) {
    final s = text.trim().toLowerCase();
    if (s.isEmpty) return null;
    // Guard dental sub-specialties BEFORE checking Pediatrics / Orthopedics so Pediatric Dentistry & Orthodontics never leak
    if (isDentalSpecialty(s)) return 'DENTAL';
    for (final entry in _canonicalSpecialtyGroups.entries) {
      for (final alias in entry.value) {
        if (s == alias || s.contains(alias)) {
          return entry.key;
        }
      }
    }
    return null;
  }

  /// Strictly matches [doctorSpecialty] against [selectedFilter] without leaking unrelated specialties.
  static bool matchesSpecialtyFilter(
    String doctorSpecialty,
    String selectedFilter, {
    List<MedicalSpecialtyModel>? specialties,
  }) {
    final filterClean = selectedFilter.trim();
    if (filterClean.isEmpty ||
        filterClean.toLowerCase() == 'all' ||
        filterClean.toLowerCase() == 'all specialties') {
      return true;
    }

    final dRaw = doctorSpecialty.trim();
    if (dRaw.isEmpty) return false;

    final fLower = filterClean.toLowerCase();
    final dLower = dRaw.toLowerCase();

    if (dLower == fLower) return true;

    // Dental family vs specific dental sub-specialty handling
    if (fLower == 'dentistry' || fLower == 'dental') {
      return isDentalSpecialty(dLower);
    }
    if (isDentalSpecialty(fLower)) {
      if (!isDentalSpecialty(dLower)) return false;
      if (fLower.contains('general dentist')) {
        return dLower.contains('general dentist') || dLower == 'dentistry' || dLower == 'dental' || dLower == 'dentist';
      }
      if (fLower.contains('orthodont')) return dLower.contains('orthodont');
      if (fLower.contains('endodont')) return dLower.contains('endodont');
      if (fLower.contains('periodont')) return dLower.contains('periodont');
      if (fLower.contains('prosthodont')) return dLower.contains('prosthodont');
      if (fLower.contains('pedodont') || fLower.contains('pediatric dentist')) {
        return dLower.contains('pedodont') || dLower.contains('pediatric dentist');
      }
      if (fLower.contains('oral')) return dLower.contains('oral') || dLower.contains('maxillofacial');
      if (fLower.contains('cosmetic')) return dLower.contains('cosmetic');
      if (fLower.contains('implant')) return dLower.contains('implant');
      return dLower == fLower;
    }

    // Never let a dental doctor match a non-dental filter
    if (isDentalSpecialty(dLower)) return false;

    // Canonical medical department matching (e.g. 'General Physician / MBBS' <-> 'General Medicine',
    // 'Neurology' <-> 'Neurologist', 'Cardiology' <-> 'Interventional Cardiology')
    final filterGroup = _resolveCanonicalGroup(fLower);
    final docGroup = _resolveCanonicalGroup(dLower);
    if (filterGroup != null || docGroup != null) {
      return filterGroup != null && filterGroup == docGroup;
    }

    // Admin Masterdata dynamic custom specialty + sub-specialty matching
    if (specialties != null) {
      for (final spec in specialties) {
        final specLower = spec.name.trim().toLowerCase();
        if (specLower == fLower) {
          if (dLower == specLower) return true;
          for (final sub in spec.subSpecialties) {
            final subLower = sub.trim().toLowerCase();
            if (subLower.isNotEmpty && (dLower == subLower || dLower.contains(subLower))) {
              return true;
            }
          }
        }
      }
    }

    return false;
  }

  static String getDefaultQualificationForSpecialty(String specialty) {
    final lower = specialty.trim().toLowerCase();
    if (isDentalSpecialty(lower)) return 'BDS, MDS';
    if (lower.contains('cardio')) return 'MBBS, MD, DM (Cardiology)';
    if (lower.contains('derma')) return 'MBBS, MD (Dermatology)';
    if (lower.contains('neuro')) return 'MBBS, MD, DM (Neurology)';
    if (lower.contains('ortho')) return 'MBBS, MS (Orthopedics)';
    if (lower.contains('pedia')) return 'MBBS, MD (Pediatrics)';
    if (lower.contains('gynec') || lower.contains('obstet')) return 'MBBS, MS (Obstetrics & Gynecology)';
    if (lower == 'ent' || lower.contains('otolaryng') || lower.contains('ear')) return 'MBBS, MS (ENT)';
    if (lower.contains('ophthal') || lower.contains('eye')) return 'MBBS, MS (Ophthalmology)';
    if (lower.contains('onco')) return 'MBBS, MD, DM (Oncology)';
    if (lower.contains('uro')) return 'MBBS, MS, MCh (Urology)';
    if (lower.contains('psych')) return 'MBBS, MD (Psychiatry)';
    if (lower.contains('gastro')) return 'MBBS, MD, DM (Gastroenterology)';
    if (lower.contains('pulmo') || lower.contains('respir')) return 'MBBS, MD (Pulmonology)';
    if (lower.contains('physio') || lower.contains('physical therapy')) return 'BPT, MPT (Physiotherapy)';
    if (lower.contains('endocrin') || lower.contains('diabet')) return 'MBBS, MD, DM (Endocrinology)';
    if (lower.contains('general medicine') ||
        lower.contains('internal medicine') ||
        lower.contains('general physician') ||
        lower == 'mbbs') {
      return 'MBBS, MD (General Medicine)';
    }
    return 'MBBS, MD';
  }

  static List<String> getConsultationTypesForSpecialty(
    String specialty, {
    List<MedicalSpecialtyModel>? specialties,
  }) {
    final list = specialties ?? defaultSpecialties;
    final lower = specialty.trim().toLowerCase();

    if (isDentalSpecialty(lower)) {
      final dentalSpec = list.firstWhere(
        (s) => s.code == 'DENTAL' || s.name.toLowerCase() == 'dentistry',
        orElse: () => defaultSpecialties.last,
      );
      return dentalSpec.consultationTypes;
    }

    for (final spec in list) {
      if (spec.name.toLowerCase() == lower ||
          lower.contains(spec.name.toLowerCase()) ||
          spec.subSpecialties.any((sub) => sub.toLowerCase() == lower)) {
        if (spec.consultationTypes.isNotEmpty) {
          return spec.consultationTypes;
        }
      }
    }

    final cleanSpec = specialty.trim().isNotEmpty ? specialty.trim() : 'Medical';
    return [
      'General Consultation',
      '$cleanSpec Specialist Evaluation',
      'Diagnostic & Lab Report Review',
      'Treatment Plan & Prescription Follow-up',
      'Preventive Screening & Second Opinion',
    ];
  }

  static const List<MedicalSpecialtyModel> defaultSpecialties = [
    MedicalSpecialtyModel(
      id: 'spec-cardiology',
      code: 'CARDIO',
      name: 'Cardiology',
      department: 'Department of Cardiology & Vascular Sciences',
      description: 'Diagnosis and treatment of heart conditions, hypertension, arrhythmias, and cardiovascular diseases.',
      iconName: 'MonitorHeart',
      defaultQualifications: 'MBBS, MD, DM (Cardiology)',
      consultationTypes: [
        'General Consultation',
        'Cardiac Evaluation & ECG Review',
        'Hypertension & Lipid Management',
        'Chest Pain & Arrhythmia Assessment',
        'Post-Angioplasty Follow-up',
      ],
      subSpecialties: ['Interventional Cardiology', 'Electrophysiology'],
      isActive: true,
      displayOrder: 1,
    ),
    MedicalSpecialtyModel(
      id: 'spec-dentistry',
      code: 'DENTAL',
      name: 'Dentistry',
      department: 'Department of Dental Sciences & Oral Healthcare',
      description: 'General dentistry, orthodontics, endodontics, root canal, periodontics, prosthodontics, and oral surgery.',
      iconName: 'HealthAndSafety',
      defaultQualifications: 'BDS, MDS',
      consultationTypes: [
        'General Consultation',
        'Dental Pain / Toothache',
        'Tooth Decay / Cavity',
        'Root Canal Consultation',
        'Orthodontics / Braces',
        'Periodontics / Gum Care',
        'Tooth Extraction',
        'Dental Cleaning & Scaling',
      ],
      subSpecialties: [
        'General Dentistry',
        'Orthodontics',
        'Endodontics',
        'Periodontics',
        'Prosthodontics',
        'Pediatric Dentistry',
        'Cosmetic Dentistry',
        'Oral & Maxillofacial Surgery',
        'Oral Surgery',
      ],
      isActive: true,
      displayOrder: 2,
    ),
    MedicalSpecialtyModel(
      id: 'spec-dermatology',
      code: 'DERM',
      name: 'Dermatology',
      department: 'Department of Dermatology, Venereology & Cosmetology',
      description: 'Skin, hair, nail disorders, acne, eczema, psoriasis, and clinical dermatological procedures.',
      iconName: 'FaceRetouchingNatural',
      defaultQualifications: 'MBBS, MD (Dermatology)',
      consultationTypes: [
        'General Consultation',
        'Skin & Acne Consultation',
        'Hair Fall & Scalp Evaluation',
        'Allergy & Rash Treatment',
        'Eczema / Psoriasis Care',
      ],
      subSpecialties: ['Clinical Dermatology', 'Cosmetology', 'Trichology'],
      isActive: true,
      displayOrder: 3,
    ),
    MedicalSpecialtyModel(
      id: 'spec-endocrinology',
      code: 'ENDO',
      name: 'Endocrinology',
      department: 'Department of Endocrinology, Diabetes & Metabolism',
      description: 'Diabetes mellitus, thyroid disorders, hormonal imbalances, osteoporosis, and metabolic care.',
      iconName: 'Bloodtype',
      defaultQualifications: 'MBBS, MD, DM (Endocrinology)',
      consultationTypes: [
        'General Consultation',
        'Comprehensive Diabetes Management',
        'Thyroid Disorder Clinic',
        'PCOS & Adrenal Hormone Review',
        'Metabolic & Bone Density Care',
      ],
      subSpecialties: ['Diabetology', 'Thyroid & Metabolic Medicine'],
      isActive: true,
      displayOrder: 4,
    ),
    MedicalSpecialtyModel(
      id: 'spec-ent',
      code: 'ENT',
      name: 'ENT',
      department: 'Department of Otorhinolaryngology (Ear, Nose & Throat)',
      description: 'Ear infections, hearing loss, sinusitis, tonsillitis, throat disorders, and vertigo management.',
      iconName: 'Hearing',
      defaultQualifications: 'MBBS, MS (ENT)',
      consultationTypes: [
        'General Consultation',
        'Ear Pain & Hearing Assessment',
        'Sinusitis & Nasal Allergy',
        'Throat & Tonsil Infection',
        'Vertigo & Balance Evaluation',
      ],
      subSpecialties: ['Otology', 'Rhinology', 'Laryngology'],
      isActive: true,
      displayOrder: 5,
    ),
    MedicalSpecialtyModel(
      id: 'spec-gastroenterology',
      code: 'GASTRO',
      name: 'Gastroenterology',
      department: 'Department of Gastroenterology & Hepatology',
      description: 'Digestive tract, stomach, liver, pancreas, acidity, IBS, and endoscopy consultations.',
      iconName: 'MedicationLiquid',
      defaultQualifications: 'MBBS, MD, DM (Gastroenterology)',
      consultationTypes: [
        'General Consultation',
        'Acidity, Reflux & Ulcer Care',
        'Liver & Hepatology Evaluation',
        'IBS & Digestive Disorder Clinic',
        'Endoscopy / Colonoscopy Review',
      ],
      subSpecialties: ['Hepatology', 'Therapeutic Endoscopy'],
      isActive: true,
      displayOrder: 6,
    ),
    MedicalSpecialtyModel(
      id: 'spec-general-medicine',
      code: 'GEN_MED',
      name: 'General Medicine',
      department: 'Department of Internal & General Medicine',
      description: 'Primary care, internal medicine, acute & chronic illnesses, fever, and preventive health checkups.',
      iconName: 'medical_services',
      defaultQualifications: 'MBBS, MD (General Medicine)',
      consultationTypes: [
        'General Consultation',
        'Fever & Viral Infection',
        'Diabetes & Blood Pressure Review',
        'Preventive Health Checkup',
        'Chronic Illness Follow-up',
      ],
      subSpecialties: ['General Physician / MBBS', 'General Physician', 'Internal Medicine', 'Family Medicine'],
      isActive: true,
      displayOrder: 7,
    ),
    MedicalSpecialtyModel(
      id: 'spec-gynecology',
      code: 'GYNEC',
      name: 'Gynecology',
      department: 'Department of Obstetrics & Gynecology',
      description: 'Women\'s reproductive health, pregnancy care, prenatal checkups, PCOS, and gynecological wellness.',
      iconName: 'PregnantWoman',
      defaultQualifications: 'MBBS, MS / DGO (Obstetrics & Gynecology)',
      consultationTypes: [
        'General Consultation',
        'Antenatal / Pregnancy Checkup',
        'PCOS & Hormonal Evaluation',
        'Menstrual Health Clinic',
        'Postnatal & Fertility Care',
      ],
      subSpecialties: ['Obstetrics', 'Fetal Medicine', 'Reproductive Medicine'],
      isActive: true,
      displayOrder: 8,
    ),
    MedicalSpecialtyModel(
      id: 'spec-neurology',
      code: 'NEURO',
      name: 'Neurology',
      department: 'Department of Neurology & Neurosciences',
      description: 'Disorders of the brain, spinal cord, peripheral nerves, migraine, epilepsy, and stroke care.',
      iconName: 'Psychology',
      defaultQualifications: 'MBBS, MD, DM (Neurology)',
      consultationTypes: [
        'General Consultation',
        'Migraine & Headache Clinic',
        'Epilepsy & Seizure Management',
        'Stroke Recovery & Neuropathy',
        'Memory & Movement Disorders',
      ],
      subSpecialties: ['Stroke Medicine', 'Epileptology'],
      isActive: true,
      displayOrder: 9,
    ),
    MedicalSpecialtyModel(
      id: 'spec-oncology',
      code: 'ONCO',
      name: 'Oncology',
      department: 'Department of Oncology & Cancer Care',
      description: 'Medical, surgical, and radiation oncology consultations, cancer screening, and follow-up care.',
      iconName: 'Biotech',
      defaultQualifications: 'MBBS, MD, DM (Medical Oncology)',
      consultationTypes: [
        'General Consultation',
        'Cancer Screening & Prevention',
        'Chemotherapy / Immunotherapy Review',
        'Second Opinion & Tumor Evaluation',
        'Oncology Follow-up Care',
      ],
      subSpecialties: ['Medical Oncology', 'Surgical Oncology', 'Radiation Oncology'],
      isActive: true,
      displayOrder: 10,
    ),
    MedicalSpecialtyModel(
      id: 'spec-ophthalmology',
      code: 'OPHTHAL',
      name: 'Ophthalmology',
      department: 'Department of Ophthalmology & Vision Sciences',
      description: 'Comprehensive eye exams, cataract, glaucoma, retina care, and vision correction.',
      iconName: 'Visibility',
      defaultQualifications: 'MBBS, MS (Ophthalmology)',
      consultationTypes: [
        'General Consultation',
        'Comprehensive Eye & Vision Exam',
        'Cataract & Lens Consultation',
        'Retina & Diabetic Eye Screening',
        'Glaucoma & Dry Eye Care',
      ],
      subSpecialties: ['Retina', 'Cornea', 'Glaucoma'],
      isActive: true,
      displayOrder: 11,
    ),
    MedicalSpecialtyModel(
      id: 'spec-orthopedics',
      code: 'ORTHO',
      name: 'Orthopedics',
      department: 'Department of Orthopedics & Joint Replacement',
      description: 'Bone, joint, ligament, spine, sports injuries, arthritis, and fracture management.',
      iconName: 'AccessibilityNew',
      defaultQualifications: 'MBBS, MS (Orthopedics)',
      consultationTypes: [
        'General Consultation',
        'Bone & Joint Consultation',
        'Back & Spine Pain Evaluation',
        'Sports Injury & Ligament Care',
        'Arthritis & Knee Replacement Review',
      ],
      subSpecialties: ['Joint Replacement', 'Spine Surgery', 'Sports Medicine'],
      isActive: true,
      displayOrder: 12,
    ),
    MedicalSpecialtyModel(
      id: 'spec-pediatrics',
      code: 'PEDIA',
      name: 'Pediatrics',
      department: 'Department of Pediatrics & Child Health',
      description: 'Comprehensive medical care for infants, children, and adolescents including vaccinations and growth tracking.',
      iconName: 'ChildCare',
      defaultQualifications: 'MBBS, MD (Pediatrics), DCH',
      consultationTypes: [
        'General Consultation',
        'Child Health & Growth Checkup',
        'Vaccination & Immunization',
        'Pediatric Fever & Infection',
        'Newborn & Infant Nutrition Care',
      ],
      subSpecialties: ['Neonatology', 'Pediatric Critical Care'],
      isActive: true,
      displayOrder: 13,
    ),
    MedicalSpecialtyModel(
      id: 'spec-physiotherapist',
      code: 'PHYSIO',
      name: 'Physiotherapist',
      department: 'Department of Physiotherapy & Rehabilitation',
      description: 'Physical therapy, musculoskeletal rehabilitation, sports injury recovery, posture correction, and mobility restoration.',
      iconName: 'DirectionsRun',
      defaultQualifications: 'BPT, MPT (Physiotherapy)',
      consultationTypes: [
        'General Consultation',
        'Musculoskeletal & Joint Rehab',
        'Back, Neck & Spine Physiotherapy',
        'Post-Surgical Rehabilitation',
        'Sports Injury & Mobility Recovery',
      ],
      subSpecialties: ['Physiotherapy', 'Physical Therapy', 'Sports Physiotherapy', 'Neuro Rehabilitation'],
      isActive: true,
      displayOrder: 14,
    ),
    MedicalSpecialtyModel(
      id: 'spec-psychiatry',
      code: 'PSYCH',
      name: 'Psychiatry',
      department: 'Department of Psychiatry & Behavioral Sciences',
      description: 'Mental health consultations, anxiety, depression, stress management, sleep disorders, and counseling.',
      iconName: 'SelfImprovement',
      defaultQualifications: 'MBBS, MD (Psychiatry)',
      consultationTypes: [
        'General Consultation',
        'Anxiety & Stress Management',
        'Depression & Mood Clinic',
        'Sleep Disorder Evaluation',
        'Behavioral & Counseling Support',
      ],
      subSpecialties: ['Adult Psychiatry', 'Child & Adolescent Psychiatry'],
      isActive: true,
      displayOrder: 15,
    ),
    MedicalSpecialtyModel(
      id: 'spec-pulmonology',
      code: 'PULMO',
      name: 'Pulmonology',
      department: 'Department of Pulmonology & Respiratory Medicine',
      description: 'Asthma, COPD, bronchitis, sleep apnea, lung infections, and allergy management.',
      iconName: 'Air',
      defaultQualifications: 'MBBS, MD (Pulmonary Medicine)',
      consultationTypes: [
        'General Consultation',
        'Asthma & Respiratory Allergy Clinic',
        'Chronic Cough & COPD Care',
        'Sleep Apnea & Breathing Study',
        'Post-Infection Lung Recovery',
      ],
      subSpecialties: ['Interventional Pulmonology', 'Sleep Medicine'],
      isActive: true,
      displayOrder: 16,
    ),
    MedicalSpecialtyModel(
      id: 'spec-urology',
      code: 'URO',
      name: 'Urology',
      department: 'Department of Urology & Renal Sciences',
      description: 'Kidney stones, urinary tract infections, prostate health, and reconstructive urology.',
      iconName: 'WaterDrop',
      defaultQualifications: 'MBBS, MS, MCh (Urology)',
      consultationTypes: [
        'General Consultation',
        'Kidney Stone Evaluation',
        'Urinary Tract Infection (UTI)',
        'Prostate Health Screening',
        'Bladder & Renal Follow-up',
      ],
      subSpecialties: ['Endourology', 'Andrology', 'Uro-Oncology'],
      isActive: true,
      displayOrder: 17,
    ),
    MedicalSpecialtyModel(
      id: 'spec-general-surgery',
      code: 'GEN_SURG',
      name: 'General Surgery',
      department: 'Department of General & Laparoscopic Surgery',
      description: 'Surgical evaluation, laparoscopic procedures, hernia, gallbladder, appendix, and minor surgical care.',
      iconName: 'local_hospital',
      defaultQualifications: 'MBBS, MS (General Surgery)',
      consultationTypes: [
        'General Consultation',
        'Surgical Evaluation',
        'Laparoscopic Surgery Consult',
        'Post-Operative Follow-up',
      ],
      subSpecialties: ['Laparoscopic Surgery', 'Gastrointestinal Surgery'],
      isActive: true,
      displayOrder: 18,
    ),
    MedicalSpecialtyModel(
      id: 'spec-nephrology',
      code: 'NEPHRO',
      name: 'Nephrology',
      department: 'Department of Nephrology & Kidney Care',
      description: 'Kidney function evaluation, chronic kidney disease management, hypertension, and dialysis consultation.',
      iconName: 'water_drop',
      defaultQualifications: 'MBBS, MD, DM (Nephrology)',
      consultationTypes: [
        'General Consultation',
        'Kidney Health Review',
        'Hypertension & Renal Care',
        'Dialysis Consultation',
      ],
      subSpecialties: ['Clinical Nephrology', 'Transplant Nephrology'],
      isActive: true,
      displayOrder: 19,
    ),
    MedicalSpecialtyModel(
      id: 'spec-rheumatology',
      code: 'RHEUM',
      name: 'Rheumatology',
      department: 'Department of Rheumatology & Clinical Immunology',
      description: 'Autoimmune conditions, rheumatoid arthritis, lupus, gout, and chronic joint inflammation.',
      iconName: 'accessibility_new',
      defaultQualifications: 'MBBS, MD, DM (Rheumatology)',
      consultationTypes: [
        'General Consultation',
        'Arthritis & Joint Pain Evaluation',
        'Autoimmune Care Review',
      ],
      subSpecialties: ['Clinical Immunology', 'Arthritis Care'],
      isActive: true,
      displayOrder: 20,
    ),
    MedicalSpecialtyModel(
      id: 'spec-hematology',
      code: 'HEMATO',
      name: 'Hematology',
      department: 'Department of Hematology & Blood Disorders',
      description: 'Anemia, clotting disorders, platelet conditions, and specialized blood diagnostics.',
      iconName: 'bloodtype',
      defaultQualifications: 'MBBS, MD, DM (Hematology)',
      consultationTypes: [
        'General Consultation',
        'Anemia & Blood Report Review',
        'Coagulation Evaluation',
      ],
      subSpecialties: ['Clinical Hematology', 'Hemato-Oncology'],
      isActive: true,
      displayOrder: 21,
    ),
    MedicalSpecialtyModel(
      id: 'spec-plastic-surgery',
      code: 'PLASTIC',
      name: 'Plastic & Reconstructive Surgery',
      department: 'Department of Plastic & Reconstructive Surgery',
      description: 'Reconstructive procedures, burn and scar management, hand surgery, and aesthetic consultations.',
      iconName: 'face_retouching_natural',
      defaultQualifications: 'MBBS, MS, MCh (Plastic Surgery)',
      consultationTypes: [
        'General Consultation',
        'Reconstructive Evaluation',
        'Scar & Aesthetic Consultation',
      ],
      subSpecialties: ['Reconstructive Surgery', 'Cosmetic Surgery'],
      isActive: true,
      displayOrder: 22,
    ),
    MedicalSpecialtyModel(
      id: 'spec-nutrition-dietetics',
      code: 'NUTRITION',
      name: 'Nutrition & Dietetics',
      department: 'Department of Clinical Nutrition & Dietetics',
      description: 'Therapeutic diet plans, weight management, diabetic nutrition, and lifestyle counseling.',
      iconName: 'medical_services',
      defaultQualifications: 'MSc (Clinical Nutrition & Dietetics)',
      consultationTypes: [
        'General Consultation',
        'Clinical Diet Planning',
        'Diabetes & Metabolic Nutrition',
      ],
      subSpecialties: ['Clinical Nutrition', 'Sports Nutrition'],
      isActive: true,
      displayOrder: 23,
    ),
  ];
}