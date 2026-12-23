import '../models/medical_specialty_model.dart';
import '../services/patient_problem_service.dart';

/// Deterministic problem-to-specialty routing result for Talk to Doctor.
/// Informational routing guidance ONLY — never a medical diagnosis.
class ProblemSpecialtyClassification {
  final String specialty;
  final String specialtyCode;
  final bool isUncertain;
  final bool isExplicit;
  final bool isEmergency;
  final String? emergencyWarning;
  final String disclaimer;

  const ProblemSpecialtyClassification({
    required this.specialty,
    required this.specialtyCode,
    required this.isUncertain,
    required this.isExplicit,
    required this.isEmergency,
    this.emergencyWarning,
    this.disclaimer = 'Informational routing guidance only — this is NOT a medical diagnosis.',
  });
}

class ProblemDoctorMatchResult {
  final ProblemSpecialtyClassification classification;
  final List<DoctorModel> matchedDoctors;
  final String effectiveSpecialty;
  final bool isGeneralMedicineFallback;
  final bool isNoDoctorsAvailable;
  final String? fallbackBannerMessage;

  const ProblemDoctorMatchResult({
    required this.classification,
    required this.matchedDoctors,
    required this.effectiveSpecialty,
    required this.isGeneralMedicineFallback,
    required this.isNoDoctorsAvailable,
    this.fallbackBannerMessage,
  });
}

/// Shared problem-based doctor matcher matching backend `specialtyClinicalConfig.js`.
class ProblemSpecialtyMatcher {
  ProblemSpecialtyMatcher._();

  static const String generalMedicineFallbackBanner =
      'No available doctors in the selected speciality. Showing General Medicine doctors.';

  static const String emergencyGuidanceMessage =
      'EMERGENCY: Your symptoms may include urgent warning signs. Call emergency services or go to the nearest emergency room immediately instead of waiting for online doctor matching.';

  static const List<String> _emergencyKeywords = [
    'chest pain',
    'chest pressure',
    'difficulty breathing',
    'cannot breathe',
    'shortness of breath',
    'unconscious',
    'passed out',
    'fainting',
    'seizure',
    'stroke',
    'slurred speech',
    'face drooping',
    'uncontrolled bleeding',
    'vomiting blood',
    'anaphylaxis',
    'throat swelling',
    'swollen lips',
    'swollen tongue',
    'crushing chest',
  ];

  static const Map<String, ({String name, List<String> keywords})> _specialtyKeywords = {
    'DERM': (
      name: 'Dermatology',
      keywords: [
        'skin', 'rash', 'rashes', 'itching', 'itchy', 'allergy', 'allergic rash',
        'eczema', 'acne', 'pimple', 'pimples', 'hives', 'psoriasis', 'fungal',
        'ringworm', 'hair loss', 'hair fall', 'dandruff', 'scalp', 'pigmentation',
        'blister', 'dermatitis', 'skin infection', 'red spots', 'dry skin', 'urticaria',
      ],
    ),
    'CARDIO': (
      name: 'Cardiology',
      keywords: [
        'heart', 'cardiac', 'chest pain', 'chest tightness', 'chest pressure',
        'chest discomfort', 'palpitations', 'irregular heartbeat', 'fast heartbeat',
        'heartbeat', 'high bp', 'high blood pressure', 'blood pressure', 'hypertension',
        'shortness of breath', 'angina', 'arrhythmia', 'cholesterol', 'ecg', 'echo',
      ],
    ),
    'DENTAL': (
      name: 'Dentistry',
      keywords: [
        'tooth', 'teeth', 'toothache', 'tooth pain', 'gum', 'gums', 'bleeding gums',
        'swollen gums', 'cavity', 'cavities', 'root canal', 'wisdom tooth', 'molar',
        'jaw pain', 'jaw', 'braces', 'aligners', 'implant', 'dental', 'dentist',
        'crown', 'sensitivity', 'bad breath', 'mouth ulcer', 'broken tooth',
      ],
    ),
    'NEURO': (
      name: 'Neurology',
      keywords: [
        'migraine', 'headache', 'seizure', 'seizures', 'epilepsy', 'stroke',
        'numbness', 'tingling', 'nerve pain', 'vertigo', 'dizziness', 'tremor',
        'memory loss', 'face drooping', 'slurred speech', 'neuropathy', 'brain',
      ],
    ),
    'ORTHO': (
      name: 'Orthopedics',
      keywords: [
        'bone', 'fracture', 'joint pain', 'knee pain', 'back pain', 'neck pain',
        'shoulder pain', 'sprain', 'ligament', 'arthritis', 'spine', 'hip pain',
        'ankle', 'orthopedic', 'muscle tear', 'slip disc', 'sciatica',
      ],
    ),
    'GYNEC': (
      name: 'Gynecology',
      keywords: [
        'period', 'periods', 'menstrual', 'pcos', 'pcod', 'pregnancy', 'pregnant',
        'prenatal', 'gynec', 'vaginal', 'pelvic pain', 'fertility', 'menopause',
        'irregular period', 'missed period',
      ],
    ),
    'PEDIA': (
      name: 'Pediatrics',
      keywords: [
        'child', 'baby', 'infant', 'newborn', 'toddler', 'kid', 'pediatric',
        'vaccination', 'immunization', 'child fever', 'growth delay',
      ],
    ),
    'ENT': (
      name: 'ENT',
      keywords: [
        'ear pain', 'ear infection', 'hearing loss', 'tinnitus', 'sinus', 'sinusitis',
        'tonsils', 'tonsil', 'sore throat', 'throat pain', 'nasal', 'blocked nose',
        'nosebleed', 'hoarse voice', 'snoring', 'ear discharge',
      ],
    ),
    'OPHTHAL': (
      name: 'Ophthalmology',
      keywords: [
        'eye', 'eyes', 'eye pain', 'red eye', 'blurred vision', 'blurry vision',
        'vision loss', 'cataract', 'glaucoma', 'conjunctivitis', 'pink eye',
        'dry eyes', 'spectacles', 'itchy eyes',
      ],
    ),
    'GASTRO': (
      name: 'Gastroenterology',
      keywords: [
        'stomach pain', 'stomach', 'acidity', 'acid reflux', 'gerd', 'gastritis',
        'bloating', 'constipation', 'diarrhea', 'loose motion', 'vomiting',
        'nausea', 'ulcer', 'liver', 'jaundice', 'indigestion', 'abdomen', 'abdominal',
      ],
    ),
    'PULMO': (
      name: 'Pulmonology',
      keywords: [
        'asthma', 'wheezing', 'chronic cough', 'lung', 'lungs', 'pneumonia',
        'bronchitis', 'tb', 'tuberculosis', 'sleep apnea', 'breathing difficulty',
      ],
    ),
    'ENDO': (
      name: 'Endocrinology',
      keywords: [
        'diabetes', 'blood sugar', 'thyroid', 'hypothyroid', 'hyperthyroid',
        'hormone', 'hormonal', 'insulin', 'obesity', 'weight gain',
      ],
    ),
    'URO': (
      name: 'Urology',
      keywords: [
        'kidney stone', 'urine', 'urinary', 'uti', 'burning urination',
        'prostate', 'bladder', 'blood in urine', 'frequent urination',
      ],
    ),
    'PSYCH': (
      name: 'Psychiatry',
      keywords: [
        'anxiety', 'depression', 'panic attack', 'stress', 'insomnia',
        'sleep disorder', 'mood swing', 'mental health', 'bipolar', 'ptsd',
      ],
    ),
    'GEN_MED': (
      name: 'General Medicine',
      keywords: [
        'fever', 'cold', 'cough', 'flu', 'viral', 'weakness', 'fatigue',
        'tiredness', 'body pain', 'body ache', 'malaise', 'chills', 'dehydration',
        'general checkup', 'general health', 'checkup', 'infection', 'head cold',
      ],
    ),
  };

  static bool hasEmergencySymptoms(String text) {
    final lower = text.trim().toLowerCase();
    if (lower.isEmpty) return false;
    return _emergencyKeywords.any((kw) => lower.contains(kw));
  }

  static ProblemSpecialtyClassification classifyProblem(
    String problemText, {
    String selectedSpecialty = 'All',
  }) {
    final cleanText = problemText.trim();
    final lower = cleanText.toLowerCase();
    final isEmergency = hasEmergencySymptoms(cleanText);
    final emergencyWarning = isEmergency ? emergencyGuidanceMessage : null;

    final cleanSelected = selectedSpecialty.trim();
    if (cleanSelected.isNotEmpty &&
        cleanSelected.toLowerCase() != 'all' &&
        cleanSelected.toLowerCase() != 'all specialties') {
      final isGenMed = _isGeneralMedicineName(cleanSelected);
      return ProblemSpecialtyClassification(
        specialty: isGenMed ? 'General Medicine' : cleanSelected,
        specialtyCode: isGenMed ? 'GEN_MED' : cleanSelected.toUpperCase(),
        isUncertain: false,
        isExplicit: true,
        isEmergency: isEmergency,
        emergencyWarning: emergencyWarning,
      );
    }

    if (lower.isEmpty) {
      return const ProblemSpecialtyClassification(
        specialty: 'General Medicine',
        specialtyCode: 'GEN_MED',
        isUncertain: true,
        isExplicit: false,
        isEmergency: false,
      );
    }

    final scored = <({String code, String name, int score})>[];
    for (final entry in _specialtyKeywords.entries) {
      int score = 0;
      for (final kw in entry.value.keywords) {
        final escaped = RegExp.escape(kw);
        final re = RegExp('(?:^|[^a-z0-9])$escaped(?:\$|[^a-z0-9])', caseSensitive: false);
        if (re.hasMatch(lower)) {
          score += kw.contains(' ') ? 3 : 2;
        }
      }
      if (score > 0) {
        scored.add((code: entry.key, name: entry.value.name, score: score));
      }
    }

    if (scored.isEmpty) {
      return ProblemSpecialtyClassification(
        specialty: 'General Medicine',
        specialtyCode: 'GEN_MED',
        isUncertain: true,
        isExplicit: false,
        isEmergency: isEmergency,
        emergencyWarning: emergencyWarning,
      );
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    final best = scored.first;
    final nonGeneral = scored.where((s) => s.code != 'GEN_MED').toList();

    // Ambiguous tie across two unrelated specialties -> safe General Medicine routing
    if (nonGeneral.length >= 2 &&
        nonGeneral[0].score == nonGeneral[1].score &&
        nonGeneral[0].score == best.score) {
      return ProblemSpecialtyClassification(
        specialty: 'General Medicine',
        specialtyCode: 'GEN_MED',
        isUncertain: true,
        isExplicit: false,
        isEmergency: isEmergency,
        emergencyWarning: emergencyWarning,
      );
    }

    final chosen = best.code == 'GEN_MED' ? best : (nonGeneral.isNotEmpty ? nonGeneral.first : best);
    return ProblemSpecialtyClassification(
      specialty: chosen.name,
      specialtyCode: chosen.code,
      isUncertain: false,
      isExplicit: false,
      isEmergency: isEmergency,
      emergencyWarning: emergencyWarning,
    );
  }

  static bool _isGeneralMedicineName(String name) {
    final lower = name.trim().toLowerCase();
    return lower == 'general medicine' ||
        lower == 'general physician' ||
        lower == 'general physician / mbbs' ||
        lower == 'internal medicine' ||
        lower == 'family medicine' ||
        lower == 'mbbs' ||
        lower == 'gen_med';
  }

  static bool isDoctorEligibleOnline(DoctorModel d) {
    if (!d.isPubliclyEligible) return false;
    if (!d.isOnline) return false;
    if (!d.onlineConsultationEnabled) return false;
    return true;
  }

  static bool doctorMatchesSpecialty(
    DoctorModel d,
    String targetSpecialty, {
    List<MedicalSpecialtyModel> specialties = const [],
  }) {
    if (MedicalSpecialtyModel.matchesSpecialtyFilter(
      d.specialty,
      targetSpecialty,
      specialties: specialties,
    )) {
      return true;
    }
    if (_isGeneralMedicineName(targetSpecialty)) {
      return _isGeneralMedicineName(d.specialty);
    }
    return false;
  }

  /// Strict eligibility + problem-specialty matching with explicit General Medicine fallback.
  /// Never returns unrelated speciality doctors!
  static ProblemDoctorMatchResult matchEligibleOnlineDoctors({
    required List<DoctorModel> allDoctors,
    required String problemText,
    String selectedSpecialty = 'All',
    List<MedicalSpecialtyModel> specialties = const [],
  }) {
    final eligibleOnline = allDoctors.where(isDoctorEligibleOnline).toList();
    final classification = classifyProblem(
      problemText,
      selectedSpecialty: selectedSpecialty,
    );

    // If neither an explicit chip nor problem text is provided yet, show total eligible online count.
    if (!classification.isExplicit && problemText.trim().isEmpty) {
      return ProblemDoctorMatchResult(
        classification: classification,
        matchedDoctors: eligibleOnline,
        effectiveSpecialty: 'All',
        isGeneralMedicineFallback: false,
        isNoDoctorsAvailable: eligibleOnline.isEmpty,
      );
    }

    final exactMatches = eligibleOnline
        .where((d) => doctorMatchesSpecialty(d, classification.specialty, specialties: specialties))
        .toList();

    if (exactMatches.isNotEmpty) {
      return ProblemDoctorMatchResult(
        classification: classification,
        matchedDoctors: exactMatches,
        effectiveSpecialty: classification.specialty,
        isGeneralMedicineFallback: false,
        isNoDoctorsAvailable: false,
      );
    }

    // Fallback strictly to eligible General Medicine doctors when target speciality is unavailable.
    final isAlreadyGenMed = _isGeneralMedicineName(classification.specialty);
    if (!isAlreadyGenMed) {
      final genMedMatches = eligibleOnline
          .where((d) => doctorMatchesSpecialty(d, 'General Medicine', specialties: specialties))
          .toList();
      if (genMedMatches.isNotEmpty) {
        return ProblemDoctorMatchResult(
          classification: classification,
          matchedDoctors: genMedMatches,
          effectiveSpecialty: 'General Medicine',
          isGeneralMedicineFallback: true,
          isNoDoctorsAvailable: false,
          fallbackBannerMessage: generalMedicineFallbackBanner,
        );
      }
    }

    return ProblemDoctorMatchResult(
      classification: classification,
      matchedDoctors: const [],
      effectiveSpecialty: classification.specialty,
      isGeneralMedicineFallback: false,
      isNoDoctorsAvailable: true,
    );
  }
}
