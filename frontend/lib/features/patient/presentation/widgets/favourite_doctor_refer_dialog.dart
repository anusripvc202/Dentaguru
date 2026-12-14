import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import 'referred_patients_sheet.dart';

/// Scrollable Refer a Friend dialog launched directly from a Favourite Doctor card.
/// Automatically preselects & associates the selected favourite doctor and specialization.
class FavouriteDoctorReferDialog extends StatefulWidget {
  final DoctorModel favouriteDoctor;
  final VoidCallback? onReferralSubmitted;

  const FavouriteDoctorReferDialog({
    super.key,
    required this.favouriteDoctor,
    this.onReferralSubmitted,
  });

  static Future<void> show(
    BuildContext context, {
    required DoctorModel favouriteDoctor,
    VoidCallback? onReferralSubmitted,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => FavouriteDoctorReferDialog(
        favouriteDoctor: favouriteDoctor,
        onReferralSubmitted: onReferralSubmitted,
      ),
    );
  }

  @override
  State<FavouriteDoctorReferDialog> createState() => _FavouriteDoctorReferDialogState();
}

class _FavouriteDoctorReferDialogState extends State<FavouriteDoctorReferDialog> {
  final PatientProblemService _patientService = PatientProblemService();
  final _formKey = GlobalKey<FormState>();

  final _friendNameController = TextEditingController();
  final _friendMobileController = TextEditingController();
  final _friendEmailController = TextEditingController();
  final _messageController = TextEditingController();

  bool _isSubmitting = false;
  String? _errorMessage;
  PatientReferral? _createdReferral;
  String? _createdReferralId;

  @override
  void dispose() {
    _friendNameController.dispose();
    _friendMobileController.dispose();
    _friendEmailController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String get _formattedDoctorName {
    final raw = widget.favouriteDoctor.name.trim();
    if (raw.isEmpty) return 'Selected Doctor';
    if (raw.toLowerCase().startsWith('dr.') || raw.toLowerCase().startsWith('dr ')) {
      return raw;
    }
    return 'Dr. $raw';
  }

  String get _doctorSpecialization {
    final spec = widget.favouriteDoctor.specialty.trim();
    return spec.isNotEmpty ? spec : 'General Consultation';
  }

  String get _clinicLocationLine {
    final doc = widget.favouriteDoctor;
    final parts = <String>[
      if (doc.clinicAddress.trim().isNotEmpty) doc.clinicAddress.trim(),
      if (doc.city.trim().isNotEmpty && !doc.clinicAddress.toLowerCase().contains(doc.city.trim().toLowerCase()))
        doc.city.trim(),
      if (doc.state.trim().isNotEmpty && !doc.clinicAddress.toLowerCase().contains(doc.state.trim().toLowerCase()))
        doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty && !doc.clinicAddress.contains(doc.pincode.trim())) doc.pincode.trim(),
    ];
    return parts.join(', ');
  }

  String? _validateName(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) {
      return 'Friend\'s full name is required';
    }
    if (trimmed.length < 2) {
      return 'Please enter at least 2 characters';
    }
    return null;
  }

  String? _validateMobile(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) {
      return 'Friend\'s mobile number is required';
    }
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final last10 = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
    if (digits.length < 10 || digits.length > 13 || !RegExp(r'^[6-9]\d{9}$').hasMatch(last10)) {
      return 'Enter a valid 10-digit mobile number';
    }
    return null;
  }

  String? _validateEmail(String? value) {
    final trimmed = (value ?? '').trim();
    if (trimmed.isEmpty) return null; // Optional
    final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');
    if (!emailRegex.hasMatch(trimmed)) {
      return 'Enter a valid email address';
    }
    return null;
  }

  Future<void> _submitReferral() async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (_isSubmitting) return;
    if (!_formKey.currentState!.validate()) return;

    final doc = widget.favouriteDoctor;
    final friendName = _friendNameController.text.trim();
    final digits = _friendMobileController.text.replaceAll(RegExp(r'[^0-9]'), '');
    final friendMobile = digits.length >= 10 ? digits.substring(digits.length - 10) : digits;
    final friendEmail = _friendEmailController.text.trim();
    final message = _messageController.text.trim();

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final resolvedCity = doc.city.trim().isNotEmpty
          ? doc.city.trim()
          : (_patientService.currentPatient.city.trim().isNotEmpty
              ? _patientService.currentPatient.city.trim()
              : 'Not specified');
      final resolvedPincode = doc.pincode.trim().isNotEmpty
          ? doc.pincode.trim()
          : (_patientService.currentPatient.pincode.trim().isNotEmpty
              ? _patientService.currentPatient.pincode.trim()
              : '000000');
      final resolvedLocation = _clinicLocationLine.isNotEmpty ? _clinicLocationLine : resolvedCity;

      final res = await _patientService.submitPatientReferral(
        referredPatientName: friendName,
        referredPatientMobile: friendMobile,
        referredPatientEmail: friendEmail,
        referredPatientAge: 'Not specified',
        referredPatientGender: 'Not specified',
        referredPatientCity: resolvedCity,
        referredPatientPincode: resolvedPincode,
        referredPatientLocation: resolvedLocation,
        requiredSpecialist: _doctorSpecialization,
        clinicalComplaint: message.isNotEmpty
            ? message
            : 'Friend referral consultation with $_formattedDoctorName',
        doctorId: doc.id.trim().isNotEmpty ? doc.id.trim() : doc.userId.trim(),
        doctorName: _formattedDoctorName,
        doctorClinicName: doc.clinicName.trim(),
        doctorLocation: resolvedLocation,
        doctorCity: doc.city.trim(),
        doctorPincode: doc.pincode.trim(),
        doctorPhone: doc.phone.trim(),
        isFriendReferral: true,
        autoCreateReferredPatient: false,
      );

      if (!mounted) return;
      if (res['success'] == true) {
        PatientReferral? parsed;
        if (res['referral'] is Map) {
          parsed = PatientReferral.fromJson(Map<String, dynamic>.from(res['referral'] as Map));
        }
        final displayId = parsed?.displayReferralId ??
            res['referralId']?.toString() ??
            'REF-${DateTime.now().millisecondsSinceEpoch}';
        setState(() {
          _isSubmitting = false;
          _createdReferral = parsed;
          _createdReferralId = displayId;
        });
        widget.onReferralSubmitted?.call();
      } else {
        setState(() {
          _isSubmitting = false;
          _errorMessage = res['message']?.toString() ?? 'Could not submit referral. Please try again.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = 'Unable to submit referral: $e';
      });
    }
  }

  Widget _buildDoctorAvatar() {
    final doc = widget.favouriteDoctor;
    final clean = doc.name.replaceAll('Dr.', '').replaceAll('Dr ', '').trim();
    final initial = clean.isNotEmpty ? clean[0].toUpperCase() : 'D';
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.gsNavy.withValues(alpha: 0.1),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: (doc.photoBytes != null && doc.photoBytes!.isNotEmpty)
          ? Image.memory(doc.photoBytes!, width: 44, height: 44, fit: BoxFit.cover)
          : (doc.profileImageUrl != null && doc.profileImageUrl!.trim().isNotEmpty)
              ? Image.network(
                  doc.profileImageUrl!.trim(),
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Text(
                    initial,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.gsNavy, fontSize: 16),
                  ),
                )
              : Text(
                  initial,
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppTheme.gsNavy, fontSize: 16),
                ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = screenWidth > 520 ? 460.0 : screenWidth - 28;

    return PatientLocaleScope(
      child: Builder(
        builder: (context) => Dialog(
      key: const Key('favourite_doctor_refer_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SizedBox(
        width: dialogWidth,
        child: _createdReferralId != null ? _buildSuccessView() : _buildFormView(),
      ),
    ),
      ),
    );
  }

  Widget _buildFormView() {
    final l10n = PatientLocaleService();
    final doc = widget.favouriteDoctor;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 12, 14),
          decoration: const BoxDecoration(
            color: AppTheme.gsNavy,
            borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.person_add_alt_1_rounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.t('refer_a_friend'),
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.t('refer_friend_subtitle'),
                      style: const TextStyle(fontSize: 11.5, color: Colors.white70),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('refer_dialog_close_btn'),
                onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                tooltip: l10n.t('close'),
              ),
            ],
          ),
        ),

        // Scrollable form body
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Preselected Favourite Doctor Banner
                  Container(
                    key: const Key('refer_dialog_preselected_doctor_card'),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        _buildDoctorAvatar(),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _formattedDoctorName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: AppTheme.textDark,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  _doctorSpecialization,
                                  if (doc.qualification.trim().isNotEmpty) doc.qualification.trim(),
                                  if (doc.experienceYears > 0) '${doc.experienceYears} yrs exp',
                                ].join(' • '),
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.primaryBlue,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (doc.clinicName.trim().isNotEmpty || _clinicLocationLine.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    if (doc.clinicName.trim().isNotEmpty) doc.clinicName.trim(),
                                    if (_clinicLocationLine.isNotEmpty) _clinicLocationLine,
                                  ].join(' • '),
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMedium),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.favorite_rounded, color: AppTheme.gsRed, size: 18),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  if (_errorMessage != null) ...[
                    Container(
                      key: const Key('refer_dialog_error_banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: const Color(0x14FE3434),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0x40FE3434)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _errorMessage!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.gsRed,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Friend's Full Name
                  _buildLabel('Friend\'s Full Name *'),
                  TextFormField(
                    key: const Key('refer_friend_name_field'),
                    controller: _friendNameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: _inputDecoration(
                      hint: 'Enter friend\'s full name',
                      icon: Icons.person_outline_rounded,
                    ),
                    validator: _validateName,
                  ),
                  const SizedBox(height: 12),

                  // Friend's Mobile Number
                  _buildLabel('Friend\'s Mobile Number *'),
                  TextFormField(
                    key: const Key('refer_friend_mobile_field'),
                    controller: _friendMobileController,
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s-]')),
                      LengthLimitingTextInputFormatter(15),
                    ],
                    decoration: _inputDecoration(
                      hint: '10-digit mobile number',
                      icon: Icons.phone_outlined,
                      prefixText: '+91 ',
                    ),
                    validator: _validateMobile,
                  ),
                  const SizedBox(height: 12),

                  // Friend's Email (Optional)
                  _buildLabel('Friend\'s Email (Optional)'),
                  TextFormField(
                    key: const Key('refer_friend_email_field'),
                    controller: _friendEmailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: _inputDecoration(
                      hint: 'friend@example.com',
                      icon: Icons.email_outlined,
                    ),
                    validator: _validateEmail,
                  ),
                  const SizedBox(height: 12),

                  // Preferred Doctor (Auto-populated, Read-only)
                  _buildLabel('Preferred Doctor'),
                  TextFormField(
                    key: const Key('refer_preferred_doctor_field'),
                    initialValue: _formattedDoctorName,
                    readOnly: true,
                    decoration: _inputDecoration(
                      hint: '',
                      icon: Icons.medical_services_outlined,
                      readOnly: true,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Doctor Specialization (Auto-populated, Read-only)
                  _buildLabel('Doctor Specialization'),
                  TextFormField(
                    key: const Key('refer_doctor_specialization_field'),
                    initialValue: _doctorSpecialization,
                    readOnly: true,
                    decoration: _inputDecoration(
                      hint: '',
                      icon: Icons.local_hospital_outlined,
                      readOnly: true,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Referral Message (Optional)
                  _buildLabel('Referral Message (Optional)'),
                  TextFormField(
                    key: const Key('refer_friend_message_field'),
                    controller: _messageController,
                    maxLines: 3,
                    minLines: 2,
                    decoration: _inputDecoration(
                      hint: 'Add a short note for the doctor (optional)...',
                      icon: Icons.notes_rounded,
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Action Buttons
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('refer_dialog_cancel_btn'),
                          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textDark,
                            side: const BorderSide(color: Color(0xFFCBD5E1)),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                          child: Text(PatientLocaleService().t('cancel'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          key: const Key('refer_dialog_submit_btn'),
                          onPressed: _isSubmitting ? null : _submitReferral,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 16),
                          label: Text(
                            _isSubmitting ? 'Submitting...' : 'Submit Referral',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessView() {
    final friendName = _createdReferral?.referredPatientName ?? _friendNameController.text.trim();
    final refStatus = _createdReferral?.status ?? 'Pending';
    final refId = _createdReferralId ?? '';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        key: const Key('refer_dialog_success_view'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: const BoxDecoration(
              color: Color(0x14047857),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_circle_rounded, color: Color(0xFF047857), size: 36),
          ),
          const SizedBox(height: 14),
          Text(PatientLocaleService().t('referral_sent_title'),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AppTheme.textDark),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            '$friendName has been referred to $_formattedDoctorName ($_doctorSpecialization).',
            style: const TextStyle(fontSize: 13, color: AppTheme.textMedium, height: 1.4),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _summaryRow('Referral ID', refId, valueKey: const Key('refer_success_id_value')),
                const SizedBox(height: 6),
                _summaryRow('Friend', friendName),
                const SizedBox(height: 6),
                _summaryRow('Doctor', _formattedDoctorName),
                const SizedBox(height: 6),
                _summaryRow('Specialization', _doctorSpecialization),
                const SizedBox(height: 6),
                _summaryRow('Status', refStatus),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('refer_success_track_btn'),
                  onPressed: () {
                    final navContext = Navigator.of(context).context;
                    Navigator.of(context).pop();
                    ReferredPatientsSheet.show(navContext);
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.gsNavy,
                    side: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(PatientLocaleService().t('my_referrals'),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  key: const Key('refer_success_done_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: Text(PatientLocaleService().t('done'), style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(String label, String value, {Key? valueKey}) {
    return Row(
      children: [
        Text(
          '$label:',
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            key: valueKey,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String hint,
    required IconData icon,
    String? prefixText,
    bool readOnly = false,
  }) {
    return InputDecoration(
      hintText: hint,
      prefixText: prefixText,
      prefixIcon: Icon(icon, size: 18, color: readOnly ? const Color(0xFF64748B) : AppTheme.gsNavy),
      filled: true,
      fillColor: readOnly ? const Color(0xFFF1F5F9) : Colors.white,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.5),
      ),
    );
  }
}
