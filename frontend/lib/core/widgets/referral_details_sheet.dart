import 'package:flutter/material.dart';
import 'gs_cached_network_image.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/referral_model.dart';
import '../services/api_service.dart';
import '../services/patient_problem_service.dart';
import '../theme/app_theme.dart';
import '../utils/clinic_directions_helper.dart';
import 'accepted_referral_whatsapp_dialog.dart';
import 'single_line_phone_text.dart';

/// Unified 7-section Referral Details bottom sheet matching the GS Health design.
/// Shared across Doctor, Clinic, and Admin dashboards with exact section order:
/// 1. Patient Details
/// 2. Referred By (Referral Source)
/// 3. Destination Doctor Details
/// 4. Destination Clinic Details
/// 5. Clinical Notes
/// 6. Referral Status
/// 7. WhatsApp Notification Status
class ReferralDetailsSheet {
  /// Optional test hook to capture tel: dialer launches in widget tests.
  @visibleForTesting
  static Future<bool> Function(String phone, String label)? debugPhoneCallOverride;

  static Future<void> show({
    required BuildContext context,
    required PatientReferral referral,
    Key? scrollKey,
    bool isAdminView = false,
    List<ClinicModel>? availableClinics,
    void Function(String phone, String label)? onCallPhone,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return ReferralDetailsContent(
          referral: referral,
          scrollKey: scrollKey ?? Key('doctor_referral_details_sheet_${referral.id}'),
          isAdminView: isAdminView,
          availableClinics: availableClinics,
          onCallPhone: onCallPhone,
          onClose: () => Navigator.of(sheetCtx).pop(),
        );
      },
    );
  }
}

class ReferralDetailsContent extends StatelessWidget {
  final PatientReferral referral;
  final Key? scrollKey;
  final bool isAdminView;
  final List<ClinicModel>? availableClinics;
  final void Function(String phone, String label)? onCallPhone;
  final VoidCallback? onClose;

  const ReferralDetailsContent({
    super.key,
    required this.referral,
    this.scrollKey,
    this.isAdminView = false,
    this.availableClinics,
    this.onCallPhone,
    this.onClose,
  });

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  String _formatDate(DateTime dt) => '${dt.day} ${_months[(dt.month - 1).clamp(0, 11)]}, ${dt.year}';

  String _formatDateTime(DateTime dt) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${_formatDate(dt)} • $h:$m $ampm';
  }

  Future<void> _launchCall(BuildContext context, String rawPhone, String label) async {
    if (onCallPhone != null) {
      onCallPhone!(rawPhone, label);
      return;
    }
    final override = ReferralDetailsSheet.debugPhoneCallOverride;
    if (override != null) {
      await override(rawPhone, label);
      return;
    }
    final cleaned = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleaned.isEmpty) return;
    final uri = Uri(scheme: 'tel', path: cleaned);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Phone ($label): $rawPhone'), backgroundColor: AppTheme.gsNavy),
        );
      }
    }
  }

  /// Resolves the referred patient's actual preferred language(s) strictly from the
  /// patient's own data (never from the doctor's languages, never assuming a default).
  String _resolvePatientPreferredLanguage(PatientReferral ref) {
    if (ref.hasReferredPatientPreferredLanguage) {
      return ref.displayReferredPatientPreferredLanguage;
    }
    final pid = (ref.referredPatientId ?? '').trim();
    final digits = ref.referredPatientMobile.replaceAll(RegExp(r'\D'), '');
    final p10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
    final svc = PatientProblemService();
    PatientProfile? matchIn(List<PatientProfile> pool) {
      if (pid.isNotEmpty) {
        for (final p in pool) {
          if (p.id.trim() == pid) return p;
        }
      }
      if (p10.length >= 10) {
        for (final p in pool) {
          final d = p.phone.replaceAll(RegExp(r'\D'), '');
          final d10 = d.length >= 10 ? d.substring(d.length - 10) : d;
          if (d10 == p10) return p;
        }
      }
      return null;
    }

    final matched = matchIn(svc.doctorOwnedPatients) ?? matchIn(svc.allPatients);
    if (matched != null && matched.hasPreferredLanguage) {
      return matched.displayPreferredLanguage;
    }
    return PatientProfile.languageNotProvidedLabel;
  }

  /// Resolves the actual Destination Clinic strictly by destination `clinicId`
  /// (never adopting the referring clinic, never using hardcoded Hyderabad data).
  ClinicModel? _resolveDestinationClinic() {
    final destId = referral.clinicId.trim();
    final refClinicId = referral.referringClinicId.trim();
    if (destId.isEmpty) return null;
    if (refClinicId.isNotEmpty && destId == refClinicId) return null;

    final clinics = availableClinics ?? PatientProblemService().allClinics;
    for (final c in clinics) {
      if (c.id.trim() == destId || c.userId.trim() == destId) {
        if (refClinicId.isNotEmpty && (c.id.trim() == refClinicId || c.userId.trim() == refClinicId)) {
          return null;
        }
        return c;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ref = referral;
    final destClinic = _resolveDestinationClinic();

    final dateStr = _formatDate(ref.referralDate);
    final patientPhone = ref.displayPatientPhone;
    final referrerName = ref.displayReferrerName;
    final referrerPhone = ref.displayReferrerPhone;
    final sourceType = ref.normalizedReferrerType;

    // Destination Doctor details (resolve registered doctor contact by doctorId if payload omitted it)
    DoctorModel? matchedDestDoctor;
    final targetDocId = ref.doctorId.trim();
    if (targetDocId.isNotEmpty) {
      for (final d in PatientProblemService().allDoctors) {
        if (d.id.trim() == targetDocId ||
            (d.userId.trim().isNotEmpty && d.userId.trim() == targetDocId)) {
          matchedDestDoctor = d;
          break;
        }
      }
    }
    final hasSpecificDoctor = ref.doctorName.trim().isNotEmpty &&
        ref.doctorName.trim().toLowerCase() != 'any available specialist' &&
        ref.destinationType != 'clinic';
    final docName = ref.doctorName.trim().isNotEmpty ? ref.doctorName.trim() : 'Any Available Specialist';
    final docSpecialty = ref.displayDoctorSpecialty;
    final docPhone = ref.hasCallableDoctorPhone
        ? ref.doctorPhone.trim()
        : ((matchedDestDoctor?.clinicPhone.replaceAll(RegExp(r'\D'), '').length ?? 0) >= 7
            ? matchedDestDoctor!.clinicPhone.trim()
            : ((matchedDestDoctor?.phone.replaceAll(RegExp(r'\D'), '').length ?? 0) >= 7
                ? matchedDestDoctor!.phone.trim()
                : ''));
    final hasCallableDocPhone =
        docPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

    // Destination Clinic details (fetched strictly from destination clinic record / referral payload)
    final clinicName = ref.effectiveDestinationClinicName.isNotEmpty
        ? ref.effectiveDestinationClinicName
        : (destClinic?.clinicName.trim() ?? '');
    final clinicCity = ref.destinationClinicCity.trim().isNotEmpty
        ? ref.destinationClinicCity.trim()
        : (destClinic?.city.trim().isNotEmpty == true ? destClinic!.city.trim() : ref.doctorCity.trim());
    final clinicDistrict = ref.destinationClinicDistrict.trim().isNotEmpty
        ? ref.destinationClinicDistrict.trim()
        : (destClinic?.district.trim() ?? '');
    final clinicState = ref.destinationClinicState.trim().isNotEmpty
        ? ref.destinationClinicState.trim()
        : (destClinic?.state.trim() ?? '');
    final clinicPincode = ref.destinationClinicPincode.trim().isNotEmpty
        ? ref.destinationClinicPincode.trim()
        : (destClinic?.pincode.trim().isNotEmpty == true ? destClinic!.pincode.trim() : ref.doctorPincode.trim());
    final clinicPhone = ref.destinationClinicPhone.trim().isNotEmpty
        ? ref.destinationClinicPhone.trim()
        : (destClinic?.phone.trim() ?? '');
    final double? clinicLat = ref.destinationClinicLatitude ?? destClinic?.latitude;
    final double? clinicLng = ref.destinationClinicLongitude ?? destClinic?.longitude;
    final String clinicPlaceId = ref.destinationClinicPlaceId.trim().isNotEmpty
        ? ref.destinationClinicPlaceId.trim()
        : (destClinic?.placeId.trim() ?? '');

    final rawCompleteAddress = ref.effectiveDestinationClinicAddress.isNotEmpty
        ? ref.effectiveDestinationClinicAddress
        : (destClinic?.displayAddress.trim() ?? '');
    final addrSegments = rawCompleteAddress.isNotEmpty
        ? rawCompleteAddress.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final buildingStreet = ref.destinationClinicBuildingStreet.trim().isNotEmpty
        ? ref.destinationClinicBuildingStreet.trim()
        : (addrSegments.isNotEmpty ? addrSegments.first : '');
    final areaLocality = ref.destinationClinicAreaLocality.trim().isNotEmpty
        ? ref.destinationClinicAreaLocality.trim()
        : (addrSegments.length > 1 &&
                addrSegments[1].toLowerCase() != clinicCity.toLowerCase() &&
                addrSegments[1].toLowerCase() != clinicState.toLowerCase() &&
                addrSegments[1] != clinicPincode
            ? addrSegments[1]
            : '');

    final composedAddressParts = <String>[];
    void addUnique(String raw) {
      final clean = raw.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (!composedAddressParts.any((p) => p.toLowerCase().contains(lower))) {
        composedAddressParts.add(clean);
      }
    }

    addUnique(rawCompleteAddress);
    addUnique(clinicCity);
    if (clinicDistrict.isNotEmpty && clinicDistrict.toLowerCase() != clinicCity.toLowerCase()) {
      addUnique(clinicDistrict);
    }
    addUnique(clinicState);
    addUnique(clinicPincode);
    final completeClinicAddress = composedAddressParts.join(', ');
    final hasClinicAddress = completeClinicAddress.isNotEmpty;
    final hasClinicCoords = ClinicDirectionsHelper.hasValidCoordinates(clinicLat, clinicLng);
    final hasCallableClinicPhone = clinicPhone.replaceAll(RegExp(r'\D'), '').length >= 7;

    // WhatsApp status styling
    final waStatusLower = ref.whatsappStatus.trim().toLowerCase();
    final Color waBg;
    final Color waFg;
    if (waStatusLower == 'delivered') {
      waBg = const Color(0xFFECFDF5);
      waFg = const Color(0xFF047857);
    } else if (waStatusLower == 'sent' || waStatusLower == 'deduplicated') {
      waBg = const Color(0xFFEFF6FF);
      waFg = const Color(0xFF1D4ED8);
    } else if (waStatusLower == 'failed') {
      waBg = const Color(0xFFFEF2F2);
      waFg = AppTheme.gsRed;
    } else {
      waBg = const Color(0xFFF1F5F9);
      waFg = const Color(0xFF475569);
    }

    final statusLower = ref.status.trim().toLowerCase();
    final Color statusBg = statusLower == 'rejected'
        ? const Color(0xFFFEF2F2)
        : (statusLower == 'accepted' || statusLower == 'completed')
            ? const Color(0xFFECFDF5)
            : AppTheme.gsNavy.withValues(alpha: 0.1);
    final Color statusFg = statusLower == 'rejected'
        ? AppTheme.gsRed
        : (statusLower == 'accepted' || statusLower == 'completed')
            ? const Color(0xFF047857)
            : AppTheme.gsNavy;

    final patientMetaParts = <String>[
      if (ref.referredPatientAge.isNotEmpty && ref.referredPatientAge.toLowerCase() != 'not specified')
        '${ref.referredPatientAge} yrs',
      if (ref.referredPatientGender.isNotEmpty && ref.referredPatientGender.toLowerCase() != 'not specified')
        ref.referredPatientGender,
      if (ref.referredPatientCity.isNotEmpty && ref.referredPatientCity.toLowerCase() != 'not specified')
        ref.referredPatientCity,
    ];

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.90,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: SingleChildScrollView(
            key: scrollKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Referral Details',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: statusBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        ref.status,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: statusFg,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Referral ID: ${ref.displayReferralId} • $dateStr',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 16),

                // ── 1. PATIENT DETAILS ──
                _sectionHeader('PATIENT DETAILS'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_patient'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ref.referredPatientName,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.phone_outlined, size: 15, color: AppTheme.gsNavy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SingleLinePhoneText(
                              patientPhone,
                              label: 'Phone: ',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                          if (ref.hasCallablePatientPhone)
                            TextButton.icon(
                              key: Key('details_call_patient_btn_${ref.id}'),
                              onPressed: () => _launchCall(context, ref.referredPatientMobile, ref.referredPatientName),
                              icon: const Icon(Icons.call_rounded, size: 15),
                              label: const Text('Call'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.gsNavy,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: const Size(0, 30),
                              ),
                            ),
                        ],
                      ),
                      if (patientMetaParts.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          patientMetaParts.join(' • '),
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                        ),
                      ],
                      if (ref.referredPatientEmail.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Email: ${ref.referredPatientEmail.trim()}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Builder(
                        builder: (_) {
                          final prefLang = _resolvePatientPreferredLanguage(ref);
                          final hasLang = prefLang != PatientProfile.languageNotProvidedLabel;
                          return Row(
                            key: const Key('referral_patient_preferred_language_row'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 1.5),
                                child: Icon(Icons.translate_rounded, size: 14.5, color: AppTheme.gsNavy),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Wrap(
                                  spacing: 4,
                                  runSpacing: 2,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    const Text(
                                      'Preferred Language:',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF334155),
                                      ),
                                    ),
                                    Text(
                                      prefLang,
                                      key: const Key('referral_patient_preferred_language_value'),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: hasLang ? FontWeight.w600 : FontWeight.w500,
                                        color: hasLang ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 2. REFERRED BY (REFERRAL SOURCE) ──
                _sectionHeader('REFERRED BY (REFERRAL SOURCE)'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_referrer'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              referrerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: AppTheme.gsNavy.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              sourceType,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.call_outlined, size: 15, color: AppTheme.gsNavy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: SingleLinePhoneText(
                              referrerPhone,
                              label: 'Referrer Phone: ',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF334155),
                              ),
                            ),
                          ),
                          if (ref.hasCallableReferrerPhone)
                            TextButton.icon(
                              key: Key('details_call_referrer_btn_${ref.id}'),
                              onPressed: () => _launchCall(context, ref.referrerPatientPhone, referrerName),
                              icon: const Icon(Icons.call_rounded, size: 15),
                              label: const Text('Call'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.gsRed,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: const Size(0, 30),
                              ),
                            ),
                        ],
                      ),
                      if (isAdminView && ref.referrerPatientEmail.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Referrer Email: ${ref.referrerPatientEmail.trim()}',
                          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 3. DESTINATION DOCTOR DETAILS ──
                _sectionHeader('DESTINATION DOCTOR DETAILS'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_doctor'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasSpecificDoctor ? docName : 'Specialist Assigned by Clinic',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Speciality: $docSpecialty',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      if (hasCallableDocPhone) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            const Icon(Icons.phone_outlined, size: 15, color: AppTheme.gsNavy),
                            const SizedBox(width: 6),
                            Expanded(
                              child: SingleLinePhoneText(
                                docPhone,
                                label: 'Doctor Phone: ',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF334155),
                                ),
                              ),
                            ),
                            TextButton.icon(
                              key: Key('details_call_doctor_btn_${ref.id}'),
                              onPressed: () => _launchCall(context, docPhone, docName),
                              icon: const Icon(Icons.call_rounded, size: 15),
                              label: const Text('Call Doctor'),
                              style: TextButton.styleFrom(
                                foregroundColor: AppTheme.gsNavy,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                minimumSize: const Size(0, 30),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 4. DESTINATION CLINIC DETAILS ──
                _sectionHeader('DESTINATION CLINIC DETAILS'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_clinic'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.local_hospital_outlined, size: 17, color: AppTheme.gsNavy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              clinicName.isNotEmpty ? clinicName : 'Clinic Details Not Available',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _kvRow(
                        'Complete Address',
                        hasClinicAddress ? completeClinicAddress : 'Clinic Address Not Available',
                        valueKey: Key('details_dest_clinic_address_${ref.id}'),
                        isMuted: !hasClinicAddress,
                      ),
                      if (buildingStreet.isNotEmpty) _kvRow('Building / Street', buildingStreet),
                      if (areaLocality.isNotEmpty) _kvRow('Area / Locality', areaLocality),
                      if (clinicCity.isNotEmpty) _kvRow('City', clinicCity),
                      if (clinicDistrict.isNotEmpty) _kvRow('District', clinicDistrict),
                      if (clinicState.isNotEmpty) _kvRow('State', clinicState),
                      if (clinicPincode.isNotEmpty) _kvRow('Pincode', clinicPincode),
                      _kvRow(
                        'Clinic Contact',
                        clinicPhone.isNotEmpty ? clinicPhone : 'Not Available',
                        isMuted: clinicPhone.isEmpty,
                      ),
                      if (hasCallableClinicPhone || hasClinicCoords || hasClinicAddress) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (hasCallableClinicPhone)
                              OutlinedButton.icon(
                                key: Key('details_call_clinic_btn_${ref.id}'),
                                onPressed: () => _launchCall(context, clinicPhone, clinicName.isNotEmpty ? clinicName : 'Clinic'),
                                icon: const Icon(Icons.call_rounded, size: 15),
                                label: const Text('Call Clinic', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.gsNavy,
                                  side: const BorderSide(color: AppTheme.gsNavy),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                  minimumSize: const Size(0, 32),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                            if (hasClinicCoords || hasClinicAddress)
                              ElevatedButton.icon(
                                key: Key('details_open_maps_btn_${ref.id}'),
                                onPressed: () => ClinicDirectionsHelper.launchGoogleMaps(
                                  context: context,
                                  latitude: clinicLat,
                                  longitude: clinicLng,
                                  placeId: clinicPlaceId,
                                  clinicName: clinicName,
                                  clinicAddress: completeClinicAddress,
                                  city: clinicCity,
                                  district: clinicDistrict,
                                  state: clinicState,
                                  pincode: clinicPincode,
                                ),
                                icon: const Icon(Icons.map_outlined, size: 15),
                                label: const Text('Open in Maps', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.gsNavy,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                  minimumSize: const Size(0, 32),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 5. CLINICAL NOTES ──
                _sectionHeader('CLINICAL NOTES'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_clinical_notes'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (ref.requiredSpecialist.isNotEmpty)
                        Text(
                          'Speciality: ${ref.requiredSpecialist}',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                      if (ref.clinicalComplaint.isNotEmpty) ...[
                        if (ref.requiredSpecialist.isNotEmpty) const SizedBox(height: 6),
                        Text(
                          ref.clinicalComplaint,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF334155),
                            height: 1.4,
                          ),
                        ),
                      ] else if (ref.requiredSpecialist.isEmpty) ...[
                        const Text(
                          'Specialist consultation requested.',
                          style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 5b. MEDICAL ATTACHMENTS (Authorized private storage access) ──
                if (ref.id.trim().isNotEmpty)
                  _ReferralAttachmentsSection(referralId: ref.id.trim()),

                // ── 6. REFERRAL STATUS ──
                _sectionHeader('REFERRAL STATUS'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_status'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Current Status:',
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: statusBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              ref.status,
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: statusFg),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      _kvRow('Referral ID', ref.displayReferralId),
                      if (ref.isAcceptedLifecycle && ref.effectiveAcceptedByDoctorName.isNotEmpty)
                        _kvRow('Accepted By', ref.effectiveAcceptedByDoctorName),
                      if (ref.hasPreferredSlot || ref.effectiveAppointmentDate.isNotEmpty)
                        _kvRow(
                          ref.isAcceptedLifecycle ? 'Confirmed Slot' : 'Preferred Slot',
                          ref.hasPreferredSlot
                              ? ref.displayPreferredSlot
                              : '${ref.effectiveAppointmentDate} • ${ref.effectiveAppointmentTime} (${ref.effectiveConsultationMode})',
                        ),
                      if (ref.appointmentStatus.isNotEmpty)
                        _kvRow('Appointment Status', ref.appointmentStatus),
                      if (ref.appointmentId != null && ref.appointmentId!.trim().isNotEmpty)
                        _kvRow('Appointment Ref', ref.appointmentId!.trim()),
                      _kvRow('Submitted On', _formatDateTime(ref.createdAt)),
                      if (ref.updatedAt.isAfter(ref.createdAt.add(const Duration(seconds: 5))))
                        _kvRow('Last Updated', _formatDateTime(ref.updatedAt)),
                      if (ref.rejectionReason != null && ref.rejectionReason!.trim().isNotEmpty)
                        _kvRow('Rejection Reason', ref.rejectionReason!.trim()),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // ── 7. WHATSAPP NOTIFICATION STATUS ──
                _sectionHeader('WHATSAPP NOTIFICATION STATUS'),
                const SizedBox(height: 8),
                _sectionCard(
                  key: const Key('referral_section_whatsapp'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.chat_outlined, size: 16, color: AppTheme.gsNavy),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: waBg,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                ref.displayWhatsAppStatusLabel,
                                key: Key('details_whatsapp_status_${ref.id}'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: waFg,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _kvRow(
                        'Recipient Number',
                        ref.effectiveWhatsAppRecipient.isNotEmpty
                            ? ref.effectiveWhatsAppRecipient
                            : 'Not Available',
                        valueKey: Key('details_whatsapp_recipient_${ref.id}'),
                        isMuted: ref.effectiveWhatsAppRecipient.isEmpty,
                      ),
                      _kvRow(
                        'Clinic Contact',
                        clinicPhone.isNotEmpty
                            ? clinicPhone
                            : (ref.effectiveDestinationClinicPhone.isNotEmpty
                                ? ref.effectiveDestinationClinicPhone
                                : 'Not Available'),
                        valueKey: Key('details_whatsapp_clinic_phone_${ref.id}'),
                        isMuted: clinicPhone.isEmpty && ref.effectiveDestinationClinicPhone.isEmpty,
                      ),
                      _kvRow(
                        'Delivery Method',
                        ref.displayWhatsAppDeliveryMethodLabel,
                        valueKey: Key('details_whatsapp_method_${ref.id}'),
                      ),
                      if (ref.whatsappMessageId.trim().isNotEmpty)
                        _kvRow('Message ID', ref.whatsappMessageId.trim()),
                      if (ref.whatsappProvider.trim().isNotEmpty && ref.whatsappProvider != 'none')
                        _kvRow('Provider', ref.whatsappProvider.trim()),
                      if (ref.whatsappApiResponse.trim().isNotEmpty)
                        _kvRow(
                          'API Response',
                          ref.whatsappApiResponse.trim(),
                          valueKey: Key('details_whatsapp_api_response_${ref.id}'),
                        ),
                      if (ref.whatsappSentAt != null)
                        _kvRow(
                          'Notification Time',
                          _formatDateTime(ref.whatsappSentAt!),
                          valueKey: Key('details_whatsapp_sent_at_${ref.id}'),
                        ),
                      if (ref.effectiveWhatsAppFailureReason.isNotEmpty)
                        _kvRow(
                          'Failure Reason',
                          ref.effectiveWhatsAppFailureReason,
                          valueKey: Key('details_whatsapp_failure_${ref.id}'),
                          isMuted: false,
                        ),
                      if (ref.isAcceptedLifecycle && !isAdminView) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            key: Key('details_send_accepted_whatsapp_btn_${ref.id}'),
                            onPressed: () => AcceptedReferralWhatsAppDialog.show(
                              context,
                              referral: ref,
                            ),
                            icon: const Icon(Icons.chat_rounded, size: 16),
                            label: const Text(
                              'Send WhatsApp Message',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF047857),
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                      if (ref.whatsappDeliverySummary.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                        const SizedBox(height: 8),
                        const Text(
                          'Recipient Delivery Breakdown',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                        ),
                        const SizedBox(height: 4),
                        ...ref.whatsappDeliverySummary.entries.map((entry) {
                          final roleLabel = entry.key.isEmpty
                              ? 'Recipient'
                              : '${entry.key[0].toUpperCase()}${entry.key.substring(1)}';
                          final map = entry.value is Map
                              ? Map<String, dynamic>.from(entry.value as Map)
                              : const <String, dynamic>{};
                          final st = (map['whatsappStatus'] ?? 'Pending').toString();
                          final recip = (map['recipient'] ?? '').toString().trim();
                          return _kvRow(
                            roleLabel,
                            recip.isNotEmpty ? '$st ($recip)' : st,
                            isMuted: st.toLowerCase() == 'notconfigured' || st.toLowerCase() == 'failed',
                          );
                        }),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    key: const Key('referral_details_close_btn'),
                    onPressed: onClose ?? () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Close', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
        color: Color(0xFF64748B),
        letterSpacing: 0.6,
      ),
    );
  }

  Widget _sectionCard({Key? key, required Widget child}) {
    return Container(
      key: key,
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: child,
    );
  }

  Widget _kvRow(String label, String value, {Key? valueKey, bool isMuted = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: SingleLinePhoneText.looksLikePhoneNumber(value) && !value.contains('\n')
                ? SingleLinePhoneText(
                    value,
                    textKey: valueKey,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isMuted ? const Color(0xFF64748B) : const Color(0xFF0F172A),
                      height: 1.35,
                    ),
                  )
                : Text(
                    value,
                    key: valueKey,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isMuted ? const Color(0xFF64748B) : const Color(0xFF0F172A),
                      height: 1.35,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ReferralAttachmentsSection extends StatefulWidget {
  final String referralId;
  const _ReferralAttachmentsSection({required this.referralId});

  @override
  State<_ReferralAttachmentsSection> createState() =>
      _ReferralAttachmentsSectionState();
}

class _ReferralAttachmentsSectionState extends State<_ReferralAttachmentsSection> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _attachments = const [];
  String? _openingRecordId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ReferralAttachmentsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.referralId != widget.referralId) {
      _load();
    }
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await ApiService().fetchReferralAttachments(widget.referralId);
      if (!mounted) return;
      if (res['success'] == true) {
        final raw = res['attachments'] is List ? res['attachments'] as List : const [];
        setState(() {
          _attachments = raw
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          _loading = false;
          _error = null;
        });
      } else {
        setState(() {
          _loading = false;
          _error = res['statusCode'] == 403 || res['statusCode'] == 401
              ? null
              : (res['message']?.toString() ?? 'Unable to load attachments.');
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = null;
      });
    }
  }

  String _formatSize(dynamic rawSize) {
    final bytes = rawSize is int ? rawSize : (int.tryParse(rawSize?.toString() ?? '') ?? 0);
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _openAttachment(Map<String, dynamic> att) async {
    final recordId = (att['id'] ?? '').toString().trim();
    if (recordId.isEmpty || _openingRecordId != null) return;
    setState(() => _openingRecordId = recordId);

    try {
      final res = await ApiService().fetchRecordFileAccess(recordId);
      if (!mounted) return;
      setState(() => _openingRecordId = null);

      final signedUrl = (res['signedUrl'] ?? '').toString().trim();
      if (res['success'] != true || signedUrl.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (res['message'] ?? 'Attachment is not accessible right now.').toString(),
            ),
            backgroundColor: AppTheme.gsRed,
          ),
        );
        return;
      }

      final fileType = (att['fileType'] ?? '').toString().toUpperCase();
      final mimeType = (att['mimeType'] ?? '').toString().toLowerCase();
      final fileName = (att['fileName'] ?? att['title'] ?? 'Attachment').toString();
      final isPdf = fileType == 'PDF' || mimeType.contains('pdf') || fileName.toLowerCase().endsWith('.pdf');

      if (isPdf) {
        final uri = Uri.tryParse(signedUrl);
        if (uri != null) {
          final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
          if (!launched && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Unable to open PDF viewer on this device.'),
                backgroundColor: AppTheme.gsRed,
              ),
            );
          }
        }
      } else {
        await showDialog<void>(
          context: context,
          builder: (dCtx) => Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          fileName,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.of(dCtx).pop(),
                      ),
                    ],
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(dCtx).size.height * 0.65,
                  ),
                  child: InteractiveViewer(
                    child: GsCachedNetworkImage(
                      imageUrl: signedUrl,
                      fit: BoxFit.contain,
                      errorWidget: const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'Unable to preview this image.',
                          style: TextStyle(color: Color(0xFF64748B)),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _openingRecordId = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Unable to open attachment right now.'),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || (_attachments.isEmpty && _error == null)) {
      return const SizedBox.shrink();
    }

    return Column(
      key: const Key('referral_section_attachments'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'MEDICAL ATTACHMENTS (${_attachments.length})',
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.5,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: _error != null
              ? Row(
                  children: [
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(fontSize: 12, color: AppTheme.gsRed),
                      ),
                    ),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                )
              : Column(
                  children: _attachments.map((att) {
                    final id = (att['id'] ?? '').toString();
                    final fileName = (att['fileName'] ?? att['title'] ?? 'Medical File').toString();
                    final fileType = (att['fileType'] ?? '').toString().toUpperCase();
                    final isPdf = fileType == 'PDF' || fileName.toLowerCase().endsWith('.pdf');
                    final sizeStr = _formatSize(att['fileSize']);
                    final isOpening = _openingRecordId == id;

                    return Container(
                      key: Key('referral_attachment_row_$id'),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: isPdf ? const Color(0xFFFEF2F2) : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              isPdf ? Icons.picture_as_pdf_rounded : Icons.image_outlined,
                              size: 18,
                              color: isPdf ? AppTheme.gsRed : AppTheme.gsNavy,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  fileName,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F172A),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  [
                                    if (fileType.isNotEmpty) fileType,
                                    if (sizeStr.isNotEmpty) sizeStr,
                                  ].join(' • '),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF64748B),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            key: Key('referral_attachment_open_btn_$id'),
                            onPressed: isOpening ? null : () => _openAttachment(att),
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            child: isOpening
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : Text(
                                    isPdf ? 'Open PDF' : 'View',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                  ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}
