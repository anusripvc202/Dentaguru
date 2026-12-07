import 'dart:async';
import 'package:flutter/material.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/responsive_modal_sheet.dart';

/// Responsive Clinic/Hospital "Refer Patient" modal bottom sheet.
///
/// Enforces:
/// - Referring clinic details auto-populated from logged-in clinic (zero manual entry).
/// - Strict clinic-scoped patient selection (search by name, patient ID, or phone; excludes deleted patients).
/// - Two clearly separated destination tabs:
///   Option A: Another Clinic / Hospital (search-only — no full list shown by default)
///   Option B: Individual Doctor (search-only — no full list shown by default)
/// - Mandatory Referral Reason + optional Notes + auto-populated Referral Date.
class ClinicReferPatientSheet extends StatefulWidget {
  final String clinicId;
  final String clinicName;
  final String clinicPhone;
  final String clinicAddress;
  final VoidCallback? onReferralSubmitted;

  const ClinicReferPatientSheet({
    super.key,
    required this.clinicId,
    required this.clinicName,
    this.clinicPhone = '',
    this.clinicAddress = '',
    this.onReferralSubmitted,
  });

  static Future<bool?> show(
    BuildContext context, {
    required String clinicId,
    required String clinicName,
    String clinicPhone = '',
    String clinicAddress = '',
    VoidCallback? onReferralSubmitted,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => ClinicReferPatientSheet(
        clinicId: clinicId,
        clinicName: clinicName,
        clinicPhone: clinicPhone,
        clinicAddress: clinicAddress,
        onReferralSubmitted: onReferralSubmitted,
      ),
    );
  }

  @override
  State<ClinicReferPatientSheet> createState() => _ClinicReferPatientSheetState();
}

class _ClinicReferPatientSheetState extends State<ClinicReferPatientSheet> {
  final TextEditingController _patientSearchCtrl = TextEditingController();
  final TextEditingController _destSearchCtrl = TextEditingController();
  final TextEditingController _reasonCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();

  bool _isLoadingPatients = true;
  String? _patientError;
  List<Map<String, dynamic>> _clinicPatients = [];
  Map<String, dynamic>? _selectedPatient;

  // 'clinic' (Option A) | 'doctor' (Option B)
  String _destinationMode = 'clinic';
  bool _isSearchingDestinations = false;
  String? _destSearchError;
  List<Map<String, dynamic>> _clinicDestResults = [];
  List<Map<String, dynamic>> _doctorDestResults = [];
  Map<String, dynamic>? _selectedDestination;

  bool _isSubmitting = false;
  String? _submitError;
  String? _reasonError;
  Timer? _destDebounce;
  Timer? _patientDebounce;

  @override
  void initState() {
    super.initState();
    _loadClinicPatients();
  }

  @override
  void dispose() {
    _destDebounce?.cancel();
    _patientDebounce?.cancel();
    _patientSearchCtrl.dispose();
    _destSearchCtrl.dispose();
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadClinicPatients({String search = ''}) async {
    if (!mounted) return;
    setState(() {
      _isLoadingPatients = true;
      _patientError = null;
    });

    final res = await ApiService().fetchClinicPatients(search: search);
    if (!mounted) return;
    setState(() {
      _isLoadingPatients = false;
      if (res.succeeded) {
        _clinicPatients = res.patients;
      } else {
        _clinicPatients = [];
        _patientError = res.error ?? 'Failed to load clinic patients.';
      }
    });
  }

  void _onPatientSearchChanged(String val) {
    _patientDebounce?.cancel();
    _patientDebounce = Timer(const Duration(milliseconds: 220), () {
      _loadClinicPatients(search: val.trim());
    });
  }

  Future<void> _runDestinationSearch(String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
        _doctorDestResults = [];
      });
      return;
    }

    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = true;
      _destSearchError = null;
    });

    final res = await ApiService().searchClinicReferralDestinations(
      type: _destinationMode,
      query: query,
    );
    if (!mounted) return;
    setState(() {
      _isSearchingDestinations = false;
      _destSearchError = res.error;
      _clinicDestResults = res.clinics;
      _doctorDestResults = res.doctors;
    });
  }

  void _onDestSearchChanged(String val) {
    _destDebounce?.cancel();
    final trimmed = val.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _isSearchingDestinations = false;
        _destSearchError = null;
        _clinicDestResults = [];
        _doctorDestResults = [];
      });
      return;
    }
    _destDebounce = Timer(const Duration(milliseconds: 220), () {
      _runDestinationSearch(trimmed);
    });
  }

  void _switchDestinationMode(String mode) {
    if (_destinationMode == mode) return;
    setState(() {
      _destinationMode = mode;
      _selectedDestination = null;
      _destSearchCtrl.clear();
      _clinicDestResults = [];
      _doctorDestResults = [];
      _destSearchError = null;
      _submitError = null;
    });
  }

  String _formatTodayLabel() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${now.day.toString().padLeft(2, '0')} ${months[now.month - 1]} ${now.year}';
  }

  Future<void> _submitReferral() async {
    final reason = _reasonCtrl.text.trim();
    final notes = _notesCtrl.text.trim();

    setState(() {
      _reasonError = reason.isEmpty ? 'Referral Reason is required.' : null;
      _submitError = null;
    });

    if (_selectedPatient == null) {
      setState(() => _submitError = 'Please select a patient from your clinic.');
      return;
    }
    if (_selectedDestination == null) {
      setState(() => _submitError = 'Please search and select a destination clinic or doctor.');
      return;
    }
    if (reason.isEmpty) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _submitError = null;
    });

    try {
      final pat = _selectedPatient!;
      final dest = _selectedDestination!;
      final isClinicDest = _destinationMode == 'clinic';
      final sessionUserId = (SessionService().currentSession?.userId ?? '').trim();
      final referrerId = sessionUserId.isNotEmpty ? sessionUserId : widget.clinicId;

      final res = await PatientProblemService().submitPatientReferral(
        referredPatientId: (pat['id'] ?? pat['patientId'] ?? '').toString().trim(),
        referredPatientName: (pat['name'] ?? '').toString().trim(),
        referredPatientMobile: (pat['phone'] ?? '').toString().trim(),
        referredPatientAge: (pat['age'] ?? '').toString().trim(),
        referredPatientGender: (pat['gender'] ?? '').toString().trim(),
        referredPatientCity: (pat['city'] ?? '').toString().trim(),
        referredPatientPincode: (pat['pincode'] ?? '').toString().trim(),
        referredPatientLocation: (pat['address'] ?? pat['city'] ?? '').toString().trim(),
        requiredSpecialist: isClinicDest
            ? 'Clinic Referral'
            : (dest['specialty'] ?? dest['speciality'] ?? 'Specialist Consultation').toString().trim(),
        clinicalComplaint: notes.isNotEmpty ? '$reason | Notes: $notes' : reason,
        referralReason: reason,
        notes: notes,
        doctorId: isClinicDest ? '' : (dest['id'] ?? '').toString().trim(),
        clinicId: isClinicDest
            ? (dest['id'] ?? dest['clinicId'] ?? '').toString().trim()
            : (dest['clinicId'] ?? '').toString().trim(),
        referrerPatientId: referrerId,
        doctorName: isClinicDest ? null : (dest['name'] ?? '').toString().trim(),
        doctorClinicName: (dest['clinicName'] ?? '').toString().trim(),
        doctorLocation: (dest['clinicAddress'] ?? dest['location'] ?? '').toString().trim(),
        doctorCity: (dest['city'] ?? '').toString().trim(),
        doctorPincode: (dest['pincode'] ?? '').toString().trim(),
        doctorPhone: (dest['phone'] ?? '').toString().trim(),
        autoCreateReferredPatient: false,
      );

      if (!mounted) return;
      if (res['success'] == true) {
        widget.onReferralSubmitted?.call();
        Navigator.of(context).pop(true);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              isClinicDest
                  ? 'Patient referred to ${dest['clinicName'] ?? 'destination clinic'} successfully.'
                  : 'Patient referred to ${dest['name'] ?? 'specialist doctor'} successfully.',
            ),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
      } else {
        setState(() {
          _isSubmitting = false;
          _submitError = res['message']?.toString() ?? 'Failed to submit referral. Please try again.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _submitError = 'Unable to submit referral: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final destQuery = _destSearchCtrl.text.trim();
    final activeResults = _destinationMode == 'clinic' ? _clinicDestResults : _doctorDestResults;
    final String clinicTitle = widget.clinicName.trim().isNotEmpty ? widget.clinicName.trim() : 'Your Clinic';

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: responsiveSheetMaxHeight(context, factor: 0.92),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 12,
            bottom: responsiveSheetBottomPadding(context, extra: 18),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.person_add_alt_1_rounded, color: AppTheme.gsNavy, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Refer Patient',
                          key: Key('clinic_refer_sheet_title'),
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          'Referring Clinic: $clinicTitle',
                          key: const Key('clinic_refer_auto_clinic_label'),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF64748B),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  ),
                ],
              ),
              const Divider(height: 20, color: Color(0xFFE2E8F0)),

              Flexible(
                child: SingleChildScrollView(
                  key: const Key('clinic_refer_patient_scroll_view'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // ── STEP 1: SELECT CLINIC PATIENT ──
                      const Text(
                        '1. Select Patient (Your Clinic Only)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        key: const Key('clinic_refer_patient_search_input'),
                        controller: _patientSearchCtrl,
                        onChanged: _onPatientSearchChanged,
                        decoration: InputDecoration(
                          hintText: 'Search patient by name, patient ID, or phone',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                          suffixIcon: _patientSearchCtrl.text.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _patientSearchCtrl.clear();
                                    _loadClinicPatients();
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_isLoadingPatients)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_patientError != null)
                        _buildInfoBanner(_patientError!, isError: true)
                      else if (_clinicPatients.isEmpty)
                        _buildInfoBanner('No matching patients found for your clinic.')
                      else
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 190),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: _clinicPatients.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final p = _clinicPatients[idx];
                              final pid = (p['id'] ?? p['patientId'] ?? '').toString().trim();
                              final pname = (p['name'] ?? 'Patient').toString().trim();
                              final pphone = (p['phone'] ?? '').toString().trim();
                              final page = (p['age'] ?? '').toString().trim();
                              final isSelected = _selectedPatient != null &&
                                  (_selectedPatient!['id'] ?? '').toString().trim() == pid;
                              final shortPid = pid.length > 10 ? pid.substring(0, 10) : pid;

                              return InkWell(
                                key: Key('clinic_refer_patient_item_$pid'),
                                onTap: () => setState(() {
                                  _selectedPatient = p;
                                  _submitError = null;
                                }),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppTheme.gsNavy.withValues(alpha: 0.08)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 17,
                                        backgroundColor: isSelected
                                            ? AppTheme.gsNavy
                                            : const Color(0xFFE2E8F0),
                                        child: Text(
                                          pname.isNotEmpty ? pname[0].toUpperCase() : 'P',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: isSelected ? Colors.white : AppTheme.gsNavy,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              pname,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              [
                                                if (shortPid.isNotEmpty) 'ID: $shortPid',
                                                if (pphone.isNotEmpty) pphone,
                                                if (page.isNotEmpty && page.toLowerCase() != 'not specified') 'Age: $page',
                                              ].join(' • '),
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                color: Color(0xFF64748B),
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        const Icon(Icons.check_circle_rounded, color: AppTheme.gsNavy, size: 20),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 18),

                      // ── STEP 2: REFER TO (CLINIC OR DOCTOR) ──
                      const Text(
                        '2. Refer To — Choose Destination',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_dest_tab_clinic'),
                              icon: Icons.local_hospital_outlined,
                              label: 'Another Clinic',
                              selected: _destinationMode == 'clinic',
                              onTap: () => _switchDestinationMode('clinic'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildModeChip(
                              key: const Key('clinic_refer_dest_tab_doctor'),
                              icon: Icons.medical_services_outlined,
                              label: 'Individual Doctor',
                              selected: _destinationMode == 'doctor',
                              onTap: () => _switchDestinationMode('doctor'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        key: const Key('clinic_refer_dest_search_input'),
                        controller: _destSearchCtrl,
                        onChanged: _onDestSearchChanged,
                        decoration: InputDecoration(
                          hintText: _destinationMode == 'clinic'
                              ? 'Search clinic by name, city, pincode, or address'
                              : 'Search doctor by name, speciality, clinic, pincode, or address',
                          prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF64748B)),
                          suffixIcon: destQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _destSearchCtrl.clear();
                                    _onDestSearchChanged('');
                                  },
                                )
                              : null,
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (destQuery.isEmpty && _selectedDestination == null)
                        _buildInfoBanner(
                          _destinationMode == 'clinic'
                              ? 'Enter a clinic name, city, pincode, or address to find a destination clinic.'
                              : 'Enter a doctor name, speciality, clinic name, or address to find a specialist doctor.',
                        )
                      else if (_isSearchingDestinations)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
                        )
                      else if (_destSearchError != null)
                        _buildInfoBanner(_destSearchError!, isError: true)
                      else if (destQuery.isNotEmpty && activeResults.isEmpty)
                        _buildInfoBanner(
                          _destinationMode == 'clinic'
                              ? 'No matching active clinics found.'
                              : 'No matching available doctors found.',
                        )
                      else if (activeResults.isNotEmpty)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 190),
                          child: ListView.separated(
                            shrinkWrap: true,
                            itemCount: activeResults.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final item = activeResults[idx];
                              final itemId = (item['id'] ?? '').toString().trim();
                              final isSelected = _selectedDestination != null &&
                                  (_selectedDestination!['id'] ?? '').toString().trim() == itemId;

                              final isClinic = _destinationMode == 'clinic';
                              final title = isClinic
                                  ? (item['clinicName'] ?? 'Clinic').toString().trim()
                                  : (item['name'] ?? 'Doctor').toString().trim();
                              final subtitle = isClinic
                                  ? [
                                      (item['clinicAddress'] ?? item['location'] ?? '').toString().trim(),
                                      (item['city'] ?? '').toString().trim(),
                                      (item['pincode'] ?? '').toString().trim(),
                                    ].where((s) => s.isNotEmpty).join(', ')
                                  : [
                                      (item['specialty'] ?? '').toString().trim(),
                                      (item['qualification'] ?? '').toString().trim(),
                                      (item['clinicName'] ?? '').toString().trim(),
                                      (item['city'] ?? '').toString().trim(),
                                    ].where((s) => s.isNotEmpty).join(' • ');
                              final contact = isClinic ? (item['phone'] ?? '').toString().trim() : '';

                              return InkWell(
                                key: Key('clinic_refer_dest_item_${_destinationMode}_$itemId'),
                                onTap: () => setState(() {
                                  _selectedDestination = item;
                                  _submitError = null;
                                }),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppTheme.gsNavy.withValues(alpha: 0.08)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 36,
                                        height: 36,
                                        decoration: BoxDecoration(
                                          color: isClinic
                                              ? const Color(0x14012A58)
                                              : const Color(0x14FE3434),
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                        child: Icon(
                                          isClinic
                                              ? Icons.local_hospital_rounded
                                              : Icons.medical_services_rounded,
                                          size: 18,
                                          color: isClinic ? AppTheme.gsNavy : AppTheme.gsRed,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    title,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      fontWeight: FontWeight.w700,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: isClinic
                                                        ? const Color(0x14012A58)
                                                        : const Color(0x14FE3434),
                                                    borderRadius: BorderRadius.circular(999),
                                                  ),
                                                  child: Text(
                                                    isClinic ? 'Clinic' : 'Doctor',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w700,
                                                      color: isClinic ? AppTheme.gsNavy : AppTheme.gsRed,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (subtitle.isNotEmpty)
                                              Text(
                                                subtitle,
                                                style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            if (contact.isNotEmpty)
                                              Text(
                                                'Contact: $contact',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppTheme.gsNavy,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                          ],
                                        ),
                                      ),
                                      if (isSelected)
                                        const Icon(Icons.check_circle_rounded, color: AppTheme.gsNavy, size: 20),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      const SizedBox(height: 18),

                      // ── STEP 3: REFERRAL FORM SUMMARY & REASON ──
                      const Text(
                        '3. Referral Details',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        key: const Key('clinic_refer_summary_card'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _summaryRow('Referring Clinic', clinicTitle),
                            _summaryRow(
                              'Patient',
                              _selectedPatient != null
                                  ? '${_selectedPatient!['name']} (${_selectedPatient!['phone'] ?? ''})'
                                  : 'Not selected yet',
                            ),
                            _summaryRow(
                              _destinationMode == 'clinic' ? 'Destination Clinic' : 'Destination Doctor',
                              _selectedDestination != null
                                  ? (_destinationMode == 'clinic'
                                      ? (_selectedDestination!['clinicName'] ?? '').toString()
                                      : '${_selectedDestination!['name']} (${_selectedDestination!['specialty'] ?? ''})')
                                  : 'Not selected yet',
                            ),
                            _summaryRow('Referral Date', _formatTodayLabel()),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      RichText(
                        text: const TextSpan(
                          text: 'Referral Reason ',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                          children: [
                            TextSpan(text: '*', style: TextStyle(color: AppTheme.gsRed)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('clinic_refer_reason_input'),
                        controller: _reasonCtrl,
                        maxLines: 2,
                        onChanged: (_) {
                          if (_reasonError != null) {
                            setState(() => _reasonError = null);
                          }
                        },
                        decoration: InputDecoration(
                          hintText: 'Enter clinical reason for referring this patient',
                          errorText: _reasonError,
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Notes / Additional Information (Optional)',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const Key('clinic_refer_notes_input'),
                        controller: _notesCtrl,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'Add relevant clinical notes or special instructions',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                          ),
                        ),
                      ),
                      if (_submitError != null) ...[
                        const SizedBox(height: 10),
                        _buildInfoBanner(_submitError!, isError: true),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          key: const Key('clinic_refer_submit_btn'),
                          onPressed: _isSubmitting ? null : _submitReferral,
                          icon: _isSubmitting
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 18, color: Colors.white),
                          label: Text(
                            _isSubmitting ? 'Submitting Referral...' : 'Submit Referral',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.gsNavy,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            elevation: 0,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModeChip({
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? AppTheme.gsNavy : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: selected ? Colors.white : AppTheme.gsNavy),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Text(
              '$label:',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoBanner(String text, {bool isError = false}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isError ? const Color(0x14FE3434) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isError ? const Color(0x40FE3434) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: isError ? AppTheme.gsRed : const Color(0xFF64748B),
        ),
      ),
    );
  }
}
