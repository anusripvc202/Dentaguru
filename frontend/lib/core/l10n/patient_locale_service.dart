import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'patient_l10n_keys.dart';
import 'translations/bn.dart';
import 'translations/en.dart';
import 'translations/gu.dart';
import 'translations/hi.dart';
import 'translations/kn.dart';
import 'translations/ml.dart';
import 'translations/mr.dart';
import 'translations/or.dart';
import 'translations/pa.dart';
import 'translations/ta.dart';
import 'translations/te.dart';
import 'translations/ur.dart';

/// Centralized Dynamic Localization Service strictly scoped to the GS HEALTH Patient App.
/// - Supports all 12 languages in the Patient App language list.
/// - Updates the entire Patient App immediately via ChangeNotifier / [PatientLocaleScope].
/// - Persists selected language per logged-in Patient ID in SharedPreferences and restores
///   automatically on login without affecting Doctor, Clinic, or Admin dashboards.
class PatientLocaleService extends ChangeNotifier {
  static final PatientLocaleService _instance = PatientLocaleService._internal();
  factory PatientLocaleService() => _instance;
  PatientLocaleService._internal();

  static const String _perPatientPrefix = 'dentaguru_patient_app_lang_';

  static const Map<String, Map<String, String>> _dictionaries = <String, Map<String, String>>{
    'en': kPatientTranslationsEn,
    'hi': kPatientTranslationsHi,
    'mr': kPatientTranslationsMr,
    'ta': kPatientTranslationsTa,
    'te': kPatientTranslationsTe,
    'kn': kPatientTranslationsKn,
    'ml': kPatientTranslationsMl,
    'bn': kPatientTranslationsBn,
    'gu': kPatientTranslationsGu,
    'pa': kPatientTranslationsPa,
    'ur': kPatientTranslationsUr,
    'or': kPatientTranslationsOr,
  };

  PatientLanguageOption _current = kPatientSupportedLanguages.first;
  String _activePatientId = '';

  PatientLanguageOption get currentLanguage => _current;
  String get languageCode => _current.code;
  String get languageName => _current.englishName;
  String get nativeLanguageName => _current.nativeName;
  bool get isRtl => _current.isRtl;
  List<String> get fontFallback => _current.fontFallback;
  String get activePatientId => _activePatientId;

  static List<PatientLanguageOption> get supportedLanguages => kPatientSupportedLanguages;

  static Map<String, String> dictionaryForCode(String code) =>
      _dictionaries[code.trim().toLowerCase()] ?? kPatientTranslationsEn;

  /// Translate a key into the active Patient App language, with optional `{param}` interpolation.
  /// Never translates dynamic medical/entity values passed inside [params].
  String t(String key, {Map<String, String>? params}) {
    final dict = _dictionaries[_current.code] ?? kPatientTranslationsEn;
    String value = dict[key] ?? kPatientTranslationsEn[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        value = value.replaceAll('{$k}', v);
      });
    }
    return value;
  }

  /// Convenience alias for localized lookup.
  String translate(String key, {Map<String, String>? params}) => t(key, params: params);

  static Map<String, String>? _englishToKeyIndex;

  /// Translates a known English UI label/message into the active Patient App language
  /// using the centralized dictionary (falls back to [englishText] if no UI key matches).
  String tr(String englishText) {
    if (_current.code == 'en') return englishText;
    final clean = englishText.trim();
    if (clean.isEmpty) return englishText;
    _englishToKeyIndex ??= <String, String>{
      for (final e in kPatientTranslationsEn.entries) e.value.trim().toLowerCase(): e.key,
    };
    final key = _englishToKeyIndex![clean.toLowerCase()];
    if (key != null) return t(key);
    return englishText;
  }

  /// Formats consultation mode labels (`Online`, `In-Person`, `In-Clinic`).
  String formatConsultationMode(String rawMode) {
    final m = rawMode.trim().toLowerCase();
    if (m.contains('online') || m.contains('video') || m.contains('tele')) return t('online');
    if (m.contains('clinic')) return t('in_clinic');
    if (m.contains('person') || m.contains('offline') || m.contains('visit')) return t('in_person');
    return rawMode;
  }

  /// Formats severity labels (`Mild`, `Moderate`, `Urgent`).
  String formatSeverity(String rawSeverity) {
    final s = rawSeverity.trim().toLowerCase();
    if (s.contains('urgent') || s.contains('high') || s.contains('severe') || s.contains('emerg')) {
      return t('severity_urgent');
    }
    if (s.contains('mod') || s.contains('med')) return t('severity_moderate');
    if (s.contains('mild') || s.contains('low')) return t('severity_mild');
    return rawSeverity;
  }

  /// Formats gender labels (`Male`, `Female`, `Other`).
  String formatGender(String rawGender) {
    final g = rawGender.trim().toLowerCase();
    if (g == 'male' || g == 'm') return t('gender_male');
    if (g == 'female' || g == 'f') return t('gender_female');
    if (g == 'other') return t('gender_other');
    return rawGender;
  }

  /// Formats Health Locker category labels.
  String formatHealthCategory(String rawCategory) {
    final c = rawCategory.trim().toLowerCase();
    if (c.contains('prescrip')) return t('prescriptions');
    if (c.contains('lab')) return t('lab_reports');
    if (c.contains('scan') || c.contains('x-ray') || c.contains('xray')) return t('scans_xrays');
    if (c.contains('diagnostic')) return t('diagnostics');
    if (c.contains('invoice') || c.contains('bill')) return t('invoices');
    if (c.contains('medical report') || c.contains('report')) return t('medical_reports');
    if (c.contains('health record') || c.contains('record')) return t('health_records');
    if (c == 'other') return t('other_label');
    return rawCategory;
  }

  /// Formats doctor availability status (`Available`, `Busy`, `Unavailable`).
  String formatAvailability(String rawStatus) {
    final s = rawStatus.trim().toLowerCase();
    if (s.contains('unavail') || s.contains('offline')) return t('unavailable');
    if (s.contains('busy')) return t('busy');
    if (s.contains('avail') || s.contains('online')) return t('available');
    return rawStatus;
  }

  /// Translates common medical specialty UI filter labels into the active Patient language.
  String formatSpecialty(String rawSpecialty) {
    final s = rawSpecialty.trim().toLowerCase();
    if (s == 'all' || s == 'all specialties') return t('all_specialties');
    if (s.contains('general medicine') || s == 'general physician') return t('spec_general_medicine');
    if (s.contains('dent') || s.contains('orthodont') || s.contains('endodont')) return t('spec_dentistry');
    if (s.contains('cardio')) return t('spec_cardiology');
    if (s.contains('derma')) return t('spec_dermatology');
    if (s.contains('pediat') || s.contains('paediat')) return t('spec_pediatrics');
    if (s.contains('orthop')) return t('spec_orthopedics');
    if (s.contains('gynec') || s.contains('gynaec') || s.contains('obstet')) return t('spec_gynecology');
    if (s.contains('neuro')) return t('spec_neurology');
    if (s == 'ent' || s.contains('ear, nose')) return t('spec_ent');
    if (s.contains('ophthalm') || s.contains('eye')) return t('spec_ophthalmology');
    if (s.contains('psychiat')) return t('spec_psychiatry');
    if (s.contains('physio')) return t('spec_physiotherapy');
    return rawSpecialty;
  }

  /// Formats an appointment status string into the active Patient App language.
  String formatStatus(String rawStatus) {
    final s = rawStatus.trim().toUpperCase();
    if (s.contains('CANCEL')) return t('status_cancelled');
    if (s.contains('COMPLET')) return t('status_completed');
    if (s.contains('RESCHED')) return t('status_rescheduled');
    if (s.contains('PROGRESS') || s.contains('STARTED')) return t('status_in_progress');
    if (s.contains('CONFIRM') || s.contains('ACCEPT')) return t('status_confirmed');
    return t('status_pending');
  }

  /// Formats a DateTime using localized month and weekday names (e.g. "Mon, 12 డిసె 2026").
  String formatDate(DateTime dt, {bool includeWeekday = true, bool includeYear = true}) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    if (target == today) return t('today');
    if (target == today.add(const Duration(days: 1))) return t('tomorrow');

    final month = t('month_${dt.month}');
    final day = t('day_${dt.weekday}');
    final base = includeYear ? '${dt.day} $month ${dt.year}' : '${dt.day} $month';
    return includeWeekday ? '$day, $base' : base;
  }

  /// Formats an ISO/YYYY-MM-DD date string safely.
  String formatDateString(String? rawDate, {bool includeWeekday = true}) {
    final clean = (rawDate ?? '').trim();
    if (clean.isEmpty) return t('status_pending');
    final parsed = DateTime.tryParse(clean);
    if (parsed == null) return clean;
    return formatDate(parsed, includeWeekday: includeWeekday);
  }

  /// Formats a clock slot (e.g. "10:30 AM") replacing AM/PM with the localized marker.
  String formatTimeSlot(String rawSlot) {
    final clean = rawSlot.trim();
    if (clean.isEmpty) return clean;
    if (_current.code == 'en') return clean;
    return clean
        .replaceAll(RegExp(r'\bAM\b', caseSensitive: false), t('am'))
        .replaceAll(RegExp(r'\bPM\b', caseSensitive: false), t('pm'));
  }

  /// Immediately updates the active Patient App language and persists it against [patientId].
  Future<void> setLanguage(
    String languageNameOrCode, {
    String? patientId,
  }) async {
    final resolved = resolvePatientLanguageOption(languageNameOrCode);
    final cleanPid = (patientId ?? _activePatientId).trim();
    if (cleanPid.isNotEmpty) {
      _activePatientId = cleanPid;
    }

    final changed = _current.code != resolved.code;
    _current = resolved;

    if (_activePatientId.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('$_perPatientPrefix$_activePatientId', resolved.englishName);
      } catch (_) {}
    }

    if (changed) {
      notifyListeners();
    } else {
      notifyListeners();
    }
  }

  /// Restores the saved preferred language for a logged-in Patient ID automatically after login.
  /// Priority:
  /// 1. Explicit backend [serverPreferredLanguage] (if non-empty)
  /// 2. Per-Patient ID local SharedPreferences (`dentaguru_patient_app_lang_<patientId>`)
  /// 3. First preferred language in [fallbackLanguages] (preferring non-English if patient explicitly chose one)
  /// 4. English default
  Future<PatientLanguageOption> restoreLanguageForPatient({
    required String patientId,
    String? serverPreferredLanguage,
    List<String>? fallbackLanguages,
  }) async {
    final cleanPid = patientId.trim();
    _activePatientId = cleanPid;

    String? chosen;

    if (serverPreferredLanguage != null && serverPreferredLanguage.trim().isNotEmpty) {
      chosen = serverPreferredLanguage.trim();
    }

    if ((chosen == null || chosen.isEmpty) && cleanPid.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final stored = prefs.getString('$_perPatientPrefix$cleanPid');
        if (stored != null && stored.trim().isNotEmpty) {
          chosen = stored.trim();
        }
      } catch (_) {}
    }

    if ((chosen == null || chosen.isEmpty) && fallbackLanguages != null && fallbackLanguages.isNotEmpty) {
      final nonEmpty = fallbackLanguages.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      if (nonEmpty.isNotEmpty) {
        // If patient registered with e.g. ['Telugu'] or ['English', 'Telugu'], pick their primary language
        final nonEnglish = nonEmpty.where((l) => l.toLowerCase() != 'english').toList();
        chosen = nonEnglish.isNotEmpty ? nonEnglish.first : nonEmpty.first;
      }
    }

    final resolved = resolvePatientLanguageOption(chosen);
    _current = resolved;

    if (cleanPid.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('$_perPatientPrefix$cleanPid', resolved.englishName);
      } catch (_) {}
    }

    notifyListeners();
    return resolved;
  }

  /// Resets ONLY the in-memory active language back to English on logout
  /// (preserves saved per-Patient ID language preferences so they restore on next login!).
  void resetInMemoryOnLogout() {
    _activePatientId = '';
    if (_current.code != 'en') {
      _current = kPatientSupportedLanguages.first;
      notifyListeners();
    }
  }
}

/// Scoped reactive wrapper for Patient App screens.
/// Automatically rebuilds descendant Patient widgets immediately when the language changes,
/// applies Unicode font fallbacks for Indian scripts (Telugu, Hindi, Tamil, etc.),
/// and keeps Doctor, Clinic, and Admin dashboards completely unaffected.
class PatientLocaleScope extends StatelessWidget {
  final Widget child;
  final PatientLocaleService? service;

  const PatientLocaleScope({
    super.key,
    required this.child,
    this.service,
  });

  static PatientLocaleService of(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<_PatientLocaleInherited>();
    return inherited?.notifier ?? PatientLocaleService();
  }

  /// Returns the scoped [PatientLocaleService] ONLY when inside a [PatientLocaleScope],
  /// returning null on Doctor, Clinic, and Admin screens so shared widgets never alter them.
  static PatientLocaleService? maybeOf(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<_PatientLocaleInherited>();
    return inherited?.notifier;
  }

  static PatientLocaleService read(BuildContext context) {
    final inherited = context.getInheritedWidgetOfExactType<_PatientLocaleInherited>();
    return inherited?.notifier ?? PatientLocaleService();
  }

  @override
  Widget build(BuildContext context) {
    final svc = service ?? PatientLocaleService();
    return AnimatedBuilder(
      animation: svc,
      builder: (context, _) {
        final baseTheme = Theme.of(context);
        final fallback = svc.fontFallback;
        final localizedTheme = fallback.isEmpty
            ? baseTheme
            : baseTheme.copyWith(
                textTheme: baseTheme.textTheme.apply(fontFamilyFallback: fallback),
                primaryTextTheme: baseTheme.primaryTextTheme.apply(fontFamilyFallback: fallback),
              );

        return _PatientLocaleInherited(
          notifier: svc,
          child: Theme(
            data: localizedTheme,
            child: Directionality(
              textDirection: svc.isRtl ? TextDirection.rtl : TextDirection.ltr,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class _PatientLocaleInherited extends InheritedNotifier<PatientLocaleService> {
  const _PatientLocaleInherited({
    required super.notifier,
    required super.child,
  });
}

/// Convenient BuildContext extension for Patient App localization (`context.pl10n.t('book_appointment')`).
extension PatientL10nBuildContextX on BuildContext {
  PatientLocaleService get pl10n => PatientLocaleScope.of(this);
}
