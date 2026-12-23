import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_share_config.dart';

/// Helper for sending direct WhatsApp messages from Doctor Dashboard appointments
/// to the patient's registered mobile number (`https://wa.me/<digits>?text=...`).
///
/// Privacy invariant:
/// - Only includes the public [clinicContactNumber] when explicitly provided.
/// - NEVER accepts or exposes a doctor's private personal phone number.
class AppointmentWhatsAppHelper {
  /// Optional compile-time public HTTPS URL (e.g., `https://.../gs-health`) whose Open Graph
  /// `og:image` points to the official GS Health logo so WhatsApp renders a rich logo preview card.
  static const String _configuredBrandPreviewUrl =
      String.fromEnvironment('GS_HEALTH_BRAND_PREVIEW_URL', defaultValue: '');

  /// Optional test hook to intercept external WhatsApp URL launches in widget tests.
  @visibleForTesting
  static Future<bool> Function(Uri uri)? debugLaunchOverride;

  /// Optional test hook to override the public HTTPS brand preview URL in unit/widget tests.
  @visibleForTesting
  static String? debugBrandPreviewUrlOverride;

  /// Returns a verified public HTTPS GS Health brand preview URL (never localhost/http)
  /// so WhatsApp link preview displays the GS Health logo card when deployed.
  static String get resolvedBrandPreviewUrl {
    final candidate = (debugBrandPreviewUrlOverride ?? _configuredBrandPreviewUrl).trim();
    if (AppShareConfig.isVerifiedWebUrl(candidate)) {
      return candidate;
    }
    final webUrl = AppShareConfig.officialWebUrl;
    if (webUrl.isNotEmpty) return webUrl;
    return '';
  }

  /// Normalizes a patient phone number to WhatsApp E.164 digits (without leading '+').
  /// Returns empty string when missing or invalid.
  static String formatWhatsAppDigits(String rawPhone) {
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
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

  /// Builds a branded GS Health appointment WhatsApp message addressed to the patient.
  static String buildDoctorAppointmentMessage({
    required String patientName,
    required String doctorName,
    required String clinicName,
    String clinicContactNumber = '',
    String clinicLocation = '',
    String locationMapUrl = '',
    required String appointmentDate,
    required String appointmentTime,
    required String consultationMode,
    String problemCategory = '',
    String statusLabel = 'Confirmed',
    String? brandPreviewUrlOverride,
  }) {
    final cleanPatient = patientName.trim().isNotEmpty ? patientName.trim() : 'Patient';
    final rawDoc = doctorName.trim();
    final cleanDoctor = rawDoc.isEmpty
        ? 'your Doctor'
        : ((rawDoc.toLowerCase().startsWith('dr.') || rawDoc.toLowerCase().startsWith('dr '))
            ? rawDoc
            : 'Dr. $rawDoc');
    final cleanClinic = clinicName.trim().isNotEmpty ? clinicName.trim() : 'GS Health Clinic';
    final cleanClinicPhone = clinicContactNumber.trim();
    final cleanLocation = clinicLocation.trim();
    final cleanMapUrl = locationMapUrl.trim();
    final cleanDate = appointmentDate.trim().isNotEmpty ? appointmentDate.trim() : 'Scheduled';
    final cleanTime = appointmentTime.trim().isNotEmpty ? appointmentTime.trim() : 'Scheduled';
    final cleanMode = consultationMode.trim().isNotEmpty ? consultationMode.trim() : 'In-Person';
    final cleanCategory = problemCategory.trim();
    final cleanStatus = statusLabel.trim().isNotEmpty ? statusLabel.trim() : 'Confirmed';
    final previewUrl = (brandPreviewUrlOverride != null && AppShareConfig.isVerifiedWebUrl(brandPreviewUrlOverride))
        ? brandPreviewUrlOverride.trim()
        : resolvedBrandPreviewUrl;

    final lines = <String>[
      '*GS HEALTH*',
      '_Smile • Care • Live Better_',
      '────────────────────',
      '',
      'Hello $cleanPatient,',
      '',
      'This is $cleanDoctor from $cleanClinic regarding your GS Health appointment ($cleanStatus).',
      '',
      'Clinic: $cleanClinic',
      if (cleanClinicPhone.isNotEmpty) 'Clinic Contact: $cleanClinicPhone',
      if (cleanLocation.isNotEmpty) 'Location: $cleanLocation',
      if (cleanMapUrl.isNotEmpty) 'Google Maps: $cleanMapUrl',
      'Date: $cleanDate',
      'Time: $cleanTime',
      'Consultation: $cleanMode',
      if (cleanCategory.isNotEmpty) 'Category: $cleanCategory',
      '',
      'Thank you for choosing *GS Health*.',
      if (previewUrl.isNotEmpty) previewUrl,
    ];
    return lines.join('\n');
  }

  /// Builds a branded GS Health referral WhatsApp message addressed strictly to the
  /// REFERRED patient's registered mobile number (never the referrer's phone).
  static String buildReferralWhatsAppMessage({
    required String patientName,
    required String referrerName,
    required String doctorName,
    String clinicName = '',
    String clinicLocation = '',
    String locationMapUrl = '',
    String specialty = '',
    String preferredDate = '',
    String preferredTime = '',
    String consultationMode = '',
    String referralId = '',
    String statusLabel = 'Pending Doctor Acceptance',
    String? brandPreviewUrlOverride,
  }) {
    final cleanPatient = patientName.trim().isNotEmpty ? patientName.trim() : 'Patient';
    final cleanReferrer = referrerName.trim().isNotEmpty ? referrerName.trim() : 'A GS Health member';
    final rawDoc = doctorName.trim();
    final cleanDoctor = rawDoc.isEmpty ? 'Specialist Doctor' : rawDoc;
    final cleanClinic = clinicName.trim();
    final cleanLocation = clinicLocation.trim();
    final cleanMapUrl = locationMapUrl.trim();
    final cleanSpecialty = specialty.trim();
    final cleanDate = preferredDate.trim();
    final cleanTime = preferredTime.trim();
    final cleanMode = consultationMode.trim();
    final cleanRefId = referralId.trim();
    final cleanStatus = statusLabel.trim().isNotEmpty ? statusLabel.trim() : 'Pending Doctor Acceptance';
    final previewUrl = (brandPreviewUrlOverride != null && AppShareConfig.isVerifiedWebUrl(brandPreviewUrlOverride))
        ? brandPreviewUrlOverride.trim()
        : resolvedBrandPreviewUrl;

    final slotLine = (cleanDate.isNotEmpty && cleanTime.isNotEmpty)
        ? '$cleanDate at $cleanTime${cleanMode.isNotEmpty ? ' ($cleanMode)' : ''}'
        : (cleanDate.isNotEmpty ? cleanDate : (cleanTime.isNotEmpty ? cleanTime : ''));

    final lines = <String>[
      '*GS HEALTH Referral*',
      '_Smile • Care • Live Better_',
      '────────────────────',
      '',
      'Hello $cleanPatient,',
      '',
      '$cleanReferrer has referred you to *$cleanDoctor* on GS Health.',
      '',
      if (cleanRefId.isNotEmpty) 'Referral ID: $cleanRefId',
      'Referred By: $cleanReferrer',
      'Receiving Doctor: $cleanDoctor',
      if (cleanSpecialty.isNotEmpty) 'Specialty: $cleanSpecialty',
      if (cleanClinic.isNotEmpty) 'Clinic: $cleanClinic',
      if (cleanLocation.isNotEmpty) 'Location: $cleanLocation',
      if (cleanMapUrl.isNotEmpty) 'Google Maps: $cleanMapUrl',
      if (slotLine.isNotEmpty) 'Preferred Slot: $slotLine',
      'Status: $cleanStatus',
      '',
      'The receiving doctor/clinic will review and confirm your appointment shortly.',
      if (previewUrl.isNotEmpty) previewUrl,
    ];
    return lines.join('\n');
  }

  /// Builds the direct `https://wa.me/<digits>?text=<message>` URI for the patient.
  static Uri? buildDirectWhatsAppUri({
    required String patientPhone,
    required String message,
  }) {
    final digits = formatWhatsAppDigits(patientPhone);
    if (digits.isEmpty) return null;
    return Uri.https('wa.me', '/$digits', {'text': message});
  }

  /// Launches WhatsApp directly to the patient's mobile number with the prefilled message.
  static Future<bool> launchDirectWhatsApp({
    required String patientPhone,
    required String message,
  }) async {
    final uri = buildDirectWhatsAppUri(
      patientPhone: patientPhone,
      message: message,
    );
    if (uri == null) return false;

    final override = debugLaunchOverride;
    if (override != null) {
      return override(uri);
    }
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
