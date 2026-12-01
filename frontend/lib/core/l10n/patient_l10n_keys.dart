import 'package:flutter/material.dart';

/// Supported language metadata for the GS HEALTH Patient App.
class PatientLanguageOption {
  final String code;
  final String englishName;
  final String nativeName;
  final bool isRtl;
  final List<String> fontFallback;

  const PatientLanguageOption({
    required this.code,
    required this.englishName,
    required this.nativeName,
    this.isRtl = false,
    this.fontFallback = const <String>[],
  });

  Locale get locale => Locale(code);
}

/// All 12 languages currently supported in the GS HEALTH Patient App.
const List<PatientLanguageOption> kPatientSupportedLanguages = <PatientLanguageOption>[
  PatientLanguageOption(
    code: 'en',
    englishName: 'English',
    nativeName: 'English',
  ),
  PatientLanguageOption(
    code: 'hi',
    englishName: 'Hindi',
    nativeName: 'हिन्दी',
    fontFallback: ['Noto Sans Devanagari', 'Nirmala UI', 'Mangal', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'mr',
    englishName: 'Marathi',
    nativeName: 'मराठी',
    fontFallback: ['Noto Sans Devanagari', 'Nirmala UI', 'Mangal', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'ta',
    englishName: 'Tamil',
    nativeName: 'தமிழ்',
    fontFallback: ['Noto Sans Tamil', 'Nirmala UI', 'Latha', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'te',
    englishName: 'Telugu',
    nativeName: 'తెలుగు',
    fontFallback: ['Noto Sans Telugu', 'Nirmala UI', 'Gautami', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'kn',
    englishName: 'Kannada',
    nativeName: 'ಕನ್ನಡ',
    fontFallback: ['Noto Sans Kannada', 'Nirmala UI', 'Tunga', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'ml',
    englishName: 'Malayalam',
    nativeName: 'മലയാളം',
    fontFallback: ['Noto Sans Malayalam', 'Nirmala UI', 'Kartika', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'bn',
    englishName: 'Bengali',
    nativeName: 'বাংলা',
    fontFallback: ['Noto Sans Bengali', 'Nirmala UI', 'Vrinda', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'gu',
    englishName: 'Gujarati',
    nativeName: 'ગુજરાતી',
    fontFallback: ['Noto Sans Gujarati', 'Nirmala UI', 'Shruti', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'pa',
    englishName: 'Punjabi',
    nativeName: 'ਪੰਜਾਬੀ',
    fontFallback: ['Noto Sans Gurmukhi', 'Nirmala UI', 'Raavi', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'ur',
    englishName: 'Urdu',
    nativeName: 'اردو',
    isRtl: true,
    fontFallback: ['Noto Nastaliq Urdu', 'Noto Naskh Arabic', 'Segoe UI', 'sans-serif'],
  ),
  PatientLanguageOption(
    code: 'or',
    englishName: 'Odia',
    nativeName: 'ଓଡ଼ିଆ',
    fontFallback: ['Noto Sans Oriya', 'Nirmala UI', 'Kalinga', 'sans-serif'],
  ),
];

/// Resolves any language name (e.g. 'Telugu', 'తెలుగు') or ISO code ('te')
/// into a canonical [PatientLanguageOption], defaulting to English.
PatientLanguageOption resolvePatientLanguageOption(String? raw) {
  final clean = (raw ?? '').trim().toLowerCase();
  if (clean.isEmpty) return kPatientSupportedLanguages.first;
  for (final opt in kPatientSupportedLanguages) {
    if (opt.code == clean ||
        opt.englishName.toLowerCase() == clean ||
        opt.nativeName.toLowerCase() == clean) {
      return opt;
    }
  }
  return kPatientSupportedLanguages.first;
}
