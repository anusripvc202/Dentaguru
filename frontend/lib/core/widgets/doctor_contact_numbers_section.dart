import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Shared mobile-responsive contact input section for Individual Doctor Registration
/// and Edit Doctor Profile:
/// - Personal Contact Number (private — Admin & authorized GS Health team only)
/// - Checkbox: "Use the same number for both contacts"
/// - Clinic Contact Number (public — visible to patients)
class DoctorContactNumbersSection extends StatelessWidget {
  static const List<String> supportedCountryCodes = [
    '+91',
    '+1',
    '+44',
    '+971',
    '+65',
    '+61',
    '+966',
  ];

  final TextEditingController personalPhoneController;
  final TextEditingController clinicPhoneController;
  final String personalCountryCode;
  final String clinicCountryCode;
  final bool useSameContactNumber;
  final ValueChanged<String> onPersonalCountryCodeChanged;
  final ValueChanged<String> onClinicCountryCodeChanged;
  final ValueChanged<bool> onUseSameChanged;
  final bool personalRequired;
  final bool clinicRequired;
  final String keyPrefix;

  const DoctorContactNumbersSection({
    super.key,
    required this.personalPhoneController,
    required this.clinicPhoneController,
    required this.personalCountryCode,
    required this.clinicCountryCode,
    required this.useSameContactNumber,
    required this.onPersonalCountryCodeChanged,
    required this.onClinicCountryCodeChanged,
    required this.onUseSameChanged,
    this.personalRequired = true,
    this.clinicRequired = false,
    this.keyPrefix = 'doc',
  });

  static String normalizeDigitsForCountry(String raw, String countryCode) {
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final cc = countryCode.replaceAll('+', '').trim();
    if (cc == '91' && digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    } else if (cc == '91' && digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    return digits;
  }

  static String? validatePhone(
    String? raw,
    String countryCode, {
    required bool required,
    required String label,
  }) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) {
      return required ? '$label is required' : null;
    }
    final digits = normalizeDigitsForCountry(trimmed, countryCode);
    if (countryCode.trim() == '+91') {
      if (!RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) {
        return 'Enter a valid 10-digit Indian mobile number';
      }
      return null;
    }
    if (!RegExp(r'^\d{7,15}$').hasMatch(digits)) {
      return 'Enter a valid mobile number (7–15 digits)';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final safePersonalCc = supportedCountryCodes.contains(personalCountryCode)
        ? personalCountryCode
        : '+91';
    final safeClinicCc = supportedCountryCodes.contains(clinicCountryCode)
        ? clinicCountryCode
        : '+91';

    return Container(
      key: Key('${keyPrefix}_doctor_contacts_section'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── A. Personal Contact Number (Private) ──
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lock_outline_rounded, size: 16, color: AppTheme.gsNavy),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Personal Contact Number',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: const Text(
                  'ADMIN & GS HEALTH ONLY',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsRed,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 86,
                child: DropdownButtonFormField<String>(
                  key: Key('${keyPrefix}_personal_cc_dropdown'),
                  initialValue: safePersonalCc,
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                  ),
                  items: supportedCountryCodes
                      .map((cc) => DropdownMenuItem<String>(
                            value: cc,
                            child: Text(
                              cc,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) onPersonalCountryCodeChanged(v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: Key('${keyPrefix}_personal_phone_field'),
                  controller: personalPhoneController,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                  cursorColor: AppTheme.gsNavy,
                  keyboardType: TextInputType.phone,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  decoration: InputDecoration(
                    labelText: 'Personal Contact Number${personalRequired ? ' *' : ''}',
                    hintText: '9876543210',
                    labelStyle: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                    floatingLabelStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.gsNavy,
                    ),
                    hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.8),
                    ),
                  ),
                  validator: (v) => validatePhone(
                    v,
                    safePersonalCc,
                    required: personalRequired,
                    label: 'Personal Contact Number',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Private contact for Admin & authorized GS Health team only. Never shown to patients.',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),

          const SizedBox(height: 10),
          // ── C. Same Number Checkbox ──
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            child: CheckboxListTile(
              key: Key('${keyPrefix}_same_contact_checkbox'),
              value: useSameContactNumber,
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text(
                'Use the same number for both contacts',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textDark,
                ),
              ),
              onChanged: (v) => onUseSameChanged(v ?? false),
            ),
          ),

          const SizedBox(height: 12),
          // ── B. Clinic Contact Number (Public) ──
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.local_hospital_outlined,
                      size: 16, color: Color(0xFF047857)),
                  SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Clinic Contact Number',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF047857),
                      ),
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: const Text(
                  'VISIBLE TO PATIENTS',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF047857),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 86,
                child: DropdownButtonFormField<String>(
                  key: Key('${keyPrefix}_clinic_cc_dropdown'),
                  initialValue: useSameContactNumber ? safePersonalCc : safeClinicCc,
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF0F172A),
                  ),
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: useSameContactNumber
                        ? const Color(0xFFF1F5F9)
                        : Colors.white,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                  ),
                  items: supportedCountryCodes
                      .map((cc) => DropdownMenuItem<String>(
                            value: cc,
                            child: Text(
                              cc,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                          ))
                      .toList(),
                  onChanged: useSameContactNumber
                      ? null
                      : (v) {
                          if (v != null) onClinicCountryCodeChanged(v);
                        },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: Key('${keyPrefix}_clinic_phone_field'),
                  controller: clinicPhoneController,
                  readOnly: useSameContactNumber,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                  cursorColor: AppTheme.gsNavy,
                  keyboardType: TextInputType.phone,
                  scrollPadding: const EdgeInsets.only(bottom: 120),
                  decoration: InputDecoration(
                    labelText:
                        'Clinic Contact Number${clinicRequired ? ' *' : ''}',
                    hintText: '9123456780',
                    labelStyle: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                    floatingLabelStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.gsNavy,
                    ),
                    hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    filled: true,
                    fillColor: useSameContactNumber
                        ? const Color(0xFFF1F5F9)
                        : Colors.white,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.8),
                    ),
                  ),
                  validator: (v) => validatePhone(
                    v,
                    useSameContactNumber ? safePersonalCc : safeClinicCc,
                    required: clinicRequired,
                    label: 'Clinic Contact Number',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Public contact number shown to patients in Find Doctors, Doctor Profile & Appointments.',
            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }
}
