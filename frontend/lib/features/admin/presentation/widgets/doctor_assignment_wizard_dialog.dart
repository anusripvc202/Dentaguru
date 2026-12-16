import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/models/doctor_availability.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/referral_slot_selector_panel.dart';

/// Responsive 4-Step Doctor Assignment & Referral Wizard:
/// Step 1 – Patient (non-truncated full patient location & pincode)
/// Step 2 – Clinic & Doctor (clean responsive search, clinic filter, location filters & doctor list)
/// Step 3 – Date & Time (live real-time doctor availability & Smart Time Slot selection)
/// Step 4 – Review & Dispatch (summary, Send Referral Request / Confirm & Dispatch, Edit Doctor, Change Date & Time, Cancel)
class DoctorAssignmentWizardDialog extends StatefulWidget {
  final PatientConsultationRequest request;
  final DoctorModel? preSelectedDoctor;
  final VoidCallback? onRegisterDoctorRequested;
  final Future<DoctorAvailabilityModel?> Function(
    String doctorId,
    DateTime date,
    String consultationMode,
  )? availabilityLoader;
  final Future<List<DoctorAvailabilityModel>> Function(String doctorId)? blockedDatesLoader;
  final Future<Map<String, dynamic>> Function({
    required DoctorModel doctor,
    required String adminNotes,
    String? preferredDate,
    String? preferredTime,
    String? consultationMode,
    bool sendReferralRequest,
  })? onDispatchOverride;

  const DoctorAssignmentWizardDialog({
    super.key,
    required this.request,
    this.preSelectedDoctor,
    this.onRegisterDoctorRequested,
    this.availabilityLoader,
    this.blockedDatesLoader,
    this.onDispatchOverride,
  });

  @override
  State<DoctorAssignmentWizardDialog> createState() => _DoctorAssignmentWizardDialogState();
}

class _DoctorAssignmentWizardDialogState extends State<DoctorAssignmentWizardDialog> {
  final PatientProblemService _problemService = PatientProblemService();
  final GlobalKey<ReferralSlotSelectorPanelState> _slotPanelKey = GlobalKey<ReferralSlotSelectorPanelState>();

  int _currentStep = 1; // 1: Patient, 2: Clinic & Doctor, 3: Date & Time, 4: Review & Dispatch
  DoctorModel? _selectedDoctor;
  ClinicModel? _selectedClinic;
  String _searchKeyword = '';
  String _selectedSpecialtyFilter = 'All';
  String _selectedAvailabilityFilter = 'All';

  final TextEditingController _stateFilterController = TextEditingController();
  final TextEditingController _cityFilterController = TextEditingController();
  final TextEditingController _pincodeFilterController = TextEditingController();
  late final TextEditingController _adminNotesController;

  List<DoctorModel>? _remoteFilteredDoctors;
  bool _isFilteringApi = false;

  // Step 3: Date & Time slot state
  DateTime _selectedSlotDate = DateTime.now();
  String? _selectedTimeSlot;
  String _selectedConsultationMode = 'In-Person';
  String? _slotConflictWarning;

  // Step 4: Dispatch state
  bool _isSubmitting = false;
  bool _sendWhatsAppConsent = true;
  String? _dispatchError;

  @override
  void initState() {
    super.initState();
    final req = widget.request;
    DoctorModel? initialDoc = widget.preSelectedDoctor;
    if (initialDoc == null && req.preferredDoctorName != null && req.preferredDoctorName!.isNotEmpty) {
      final pName = req.preferredDoctorName!.toLowerCase();
      for (final d in _problemService.allDoctors) {
        if (d.name.toLowerCase().contains(pName) || pName.contains(d.name.toLowerCase())) {
          initialDoc = d;
          break;
        }
      }
    }
    _selectedDoctor = initialDoc ?? (_problemService.allDoctors.isNotEmpty ? _problemService.allDoctors.first : null);
    if (_selectedDoctor != null) {
      _selectedConsultationMode = _selectedDoctor!.supportsInPersonConsultation ? 'In-Person' : 'Online';
      _syncClinicFromDoctor(_selectedDoctor!);
    }

    final defaultNote = (req.preferredDoctorName != null && req.preferredDoctorName!.isNotEmpty)
        ? 'Patient-referred specialist request to ${req.preferredDoctorName} reviewed and clinically approved for consultation.'
        : 'Recommended for specialized clinical evaluation and care.';
    _adminNotesController = TextEditingController(text: defaultNote);
  }

  void _syncClinicFromDoctor(DoctorModel doc) {
    for (final c in _problemService.allClinics) {
      if ((doc.clinicId.trim().isNotEmpty && c.id.trim() == doc.clinicId.trim()) ||
          (doc.clinicName.trim().isNotEmpty && c.clinicName.trim().toLowerCase() == doc.clinicName.trim().toLowerCase())) {
        _selectedClinic = c;
        return;
      }
    }
  }

  @override
  void dispose() {
    _stateFilterController.dispose();
    _cityFilterController.dispose();
    _pincodeFilterController.dispose();
    _adminNotesController.dispose();
    super.dispose();
  }

  String _formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _applyLocationFilters() async {
    setState(() => _isFilteringApi = true);
    final stVal = _stateFilterController.text.trim();
    final cityVal = _cityFilterController.text.trim();
    final pinVal = _pincodeFilterController.text.trim();
    if (stVal.isEmpty && cityVal.isEmpty && pinVal.isEmpty) {
      setState(() {
        _remoteFilteredDoctors = null;
        _isFilteringApi = false;
      });
      return;
    }
    try {
      final res = await _problemService.fetchDoctorsFiltered(
        state: stVal.isNotEmpty ? stVal : null,
        city: cityVal.isNotEmpty ? cityVal : null,
        pincode: pinVal.isNotEmpty ? pinVal : null,
      );
      if (!mounted) return;
      setState(() {
        _remoteFilteredDoctors = res;
        _isFilteringApi = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isFilteringApi = false);
    }
  }

  void _resetAllFilters() {
    setState(() {
      _searchKeyword = '';
      _selectedClinic = null;
      _selectedSpecialtyFilter = 'All';
      _selectedAvailabilityFilter = 'All';
      _stateFilterController.clear();
      _cityFilterController.clear();
      _pincodeFilterController.clear();
      _remoteFilteredDoctors = null;
    });
  }

  List<DoctorModel> _computeFilteredDoctors({required ValueSetter<bool> setFallbackFlag}) {
    final req = widget.request;
    final sourceDoctors = _remoteFilteredDoctors ?? _problemService.allDoctors;
    final searchTrim = _searchKeyword.trim().toLowerCase();

    final exactFiltered = sourceDoctors.where((doc) {
      if (_selectedClinic != null) {
        final byId = _selectedClinic!.id.trim().isNotEmpty && doc.clinicId.trim() == _selectedClinic!.id.trim();
        final byName = _selectedClinic!.clinicName.trim().isNotEmpty &&
            doc.clinicName.trim().toLowerCase() == _selectedClinic!.clinicName.trim().toLowerCase();
        if (!byId && !byName) return false;
      }
      final matchesSearch = searchTrim.isEmpty ||
          doc.name.toLowerCase().contains(searchTrim) ||
          doc.specialty.toLowerCase().contains(searchTrim) ||
          doc.clinicName.toLowerCase().contains(searchTrim) ||
          doc.city.toLowerCase().contains(searchTrim) ||
          doc.pincode.contains(searchTrim) ||
          doc.state.toLowerCase().contains(searchTrim) ||
          doc.clinicAddress.toLowerCase().contains(searchTrim);
      final matchesSpecialty = MedicalSpecialtyModel.matchesSpecialtyFilter(doc.specialty, _selectedSpecialtyFilter);
      final matchesAvailability = _selectedAvailabilityFilter == 'All' ||
          doc.status.toLowerCase() == _selectedAvailabilityFilter.toLowerCase();
      final matchesState = _stateFilterController.text.trim().isEmpty ||
          doc.state.toLowerCase().contains(_stateFilterController.text.trim().toLowerCase());
      final matchesCity = _cityFilterController.text.trim().isEmpty ||
          doc.city.toLowerCase().contains(_cityFilterController.text.trim().toLowerCase()) ||
          doc.clinicAddress.toLowerCase().contains(_cityFilterController.text.trim().toLowerCase());
      final matchesPincode = _pincodeFilterController.text.trim().isEmpty ||
          doc.pincode.contains(_pincodeFilterController.text.trim());
      return matchesSearch && matchesSpecialty && matchesAvailability && matchesState && matchesCity && matchesPincode;
    }).toList();

    List<DoctorModel> result;
    if (exactFiltered.isNotEmpty) {
      setFallbackFlag(false);
      result = exactFiltered;
    } else if (sourceDoctors.isNotEmpty && _selectedClinic == null) {
      setFallbackFlag(true);
      result = sourceDoctors.where((doc) {
        final matchesSpecialty = MedicalSpecialtyModel.matchesSpecialtyFilter(doc.specialty, _selectedSpecialtyFilter);
        final matchesAvailability = _selectedAvailabilityFilter == 'All' ||
            doc.status.toLowerCase() == _selectedAvailabilityFilter.toLowerCase();
        return matchesSpecialty && matchesAvailability;
      }).toList();
    } else {
      setFallbackFlag(false);
      result = [];
    }

    final targetCity = (searchTrim.isNotEmpty && RegExp(r'^[a-zA-Z\s]+$').hasMatch(searchTrim))
        ? searchTrim
        : (_cityFilterController.text.trim().isNotEmpty ? _cityFilterController.text.trim() : req.city);
    final targetPincode = (searchTrim.isNotEmpty && RegExp(r'^\d+$').hasMatch(searchTrim))
        ? searchTrim
        : (_pincodeFilterController.text.trim().isNotEmpty ? _pincodeFilterController.text.trim() : req.pincode);
    final targetState = _stateFilterController.text.trim().isNotEmpty ? _stateFilterController.text.trim() : req.state;

    result.sort((a, b) {
      final tierA = a.getLocationMatchTier(targetState, targetCity, targetPincode);
      final tierB = b.getLocationMatchTier(targetState, targetCity, targetPincode);
      if (tierA != tierB) return tierA.compareTo(tierB);
      return b.rating.compareTo(a.rating);
    });
    return result;
  }

  Future<void> _handleProceedToReview() async {
    if (_selectedDoctor == null) return;
    if (_selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty) {
      final freshAvail = await _slotPanelKey.currentState?.refreshAvailability();
      if (!mounted) return;
      if (freshAvail != null) {
        final stillOpen = freshAvail.availableSlots.any(
          (s) => s.trim().toLowerCase() == _selectedTimeSlot!.trim().toLowerCase(),
        );
        if (!stillOpen) {
          setState(() {
            _slotConflictWarning =
                'The selected slot ($_selectedTimeSlot) is no longer available. Please pick another open time slot.';
            _selectedTimeSlot = null;
          });
          return;
        }
      }
    }
    setState(() {
      _slotConflictWarning = null;
      _dispatchError = null;
      _currentStep = 4;
    });
  }

  Future<void> _handleSendReferralDispatch() async {
    if (_selectedDoctor == null || _isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _dispatchError = null;
    });

    final doc = _selectedDoctor!;
    final req = widget.request;
    final prefDate = (_selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? _formatYmd(_selectedSlotDate)
        : null;
    final prefTime = (_selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? _selectedTimeSlot!.trim()
        : null;
    final prefMode = prefTime != null ? _selectedConsultationMode : null;
    final notes = _adminNotesController.text.trim();

    try {
      if (widget.onDispatchOverride != null) {
        final res = await widget.onDispatchOverride!(
          doctor: doc,
          adminNotes: notes,
          preferredDate: prefDate,
          preferredTime: prefTime,
          consultationMode: prefMode,
          sendReferralRequest: true,
        );
        if (!mounted) return;
        if (res['success'] == true) {
          Navigator.of(context).pop(res);
        } else {
          setState(() {
            _isSubmitting = false;
            _dispatchError = res['message']?.toString() ?? 'Could not dispatch referral request.';
            if (res['conflict'] == true) {
              _slotConflictWarning = _dispatchError;
              _selectedTimeSlot = null;
              _currentStep = 3;
            }
          });
        }
        return;
      }

      // 1. Persist doctor assignment on consultation request
      final assignRes = await _problemService.assignDoctorToRequest(
        requestId: req.id,
        doctor: doc,
        adminNotes: notes,
      );
      if (assignRes['success'] != true) {
        if (!mounted) return;
        setState(() {
          _isSubmitting = false;
          _slotConflictWarning =
              (assignRes['message'] ?? 'Failed to assign doctor to this consultation request.').toString();
        });
        return;
      }

      // 2. Submit backend referral request (creates referral ID + backend WhatsApp alerts + Admin/Doctor/Clinic tracking)
      final refRes = await _problemService.submitPatientReferral(
        referredPatientId: (req.patientId ?? '').trim().isNotEmpty ? req.patientId!.trim() : null,
        referredPatientName: req.patientName,
        referredPatientMobile: req.patientPhone,
        referredPatientAge: 'Not specified',
        referredPatientGender: 'Not specified',
        referredPatientCity: req.getDisplayCity(_problemService.allPatients),
        referredPatientPincode: req.getDisplayPincode(_problemService.allPatients),
        referredPatientLocation: req.getDisplayCity(_problemService.allPatients),
        requiredSpecialist: doc.specialty.isNotEmpty ? doc.specialty : req.problemCategory,
        clinicalComplaint: notes.isNotEmpty ? notes : req.problemDescription,
        doctorId: doc.id,
        clinicId: _selectedClinic?.id ?? doc.clinicId,
        doctorName: doc.name,
        doctorClinicName: _selectedClinic?.clinicName ?? doc.clinicName,
        doctorLocation: _selectedClinic?.displayAddress ?? doc.clinicAddress,
        doctorCity: doc.city,
        doctorPincode: doc.pincode,
        doctorPhone: doc.phone,
        preferredDate: prefDate,
        preferredTime: prefTime,
        consultationMode: prefMode,
        sendWhatsApp: _sendWhatsAppConsent,
        whatsappConsent: _sendWhatsAppConsent,
      );

      if (!mounted) return;
      if (refRes['conflict'] == true && refRes['isDuplicate'] != true) {
        setState(() {
          _isSubmitting = false;
          _slotConflictWarning =
              refRes['message']?.toString() ?? 'The selected time slot is no longer available. Please choose another slot.';
          _selectedTimeSlot = null;
          _currentStep = 3;
        });
        return;
      }

      Navigator.of(context).pop(refRes);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Referral request sent for ${req.patientName} to ${doc.name}'
            '${prefTime != null ? ' ($prefDate • $prefTime)' : ''}.',
          ),
          backgroundColor: AppTheme.gsNavy,
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _dispatchError = 'Dispatch failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final req = widget.request;
    final media = MediaQuery.of(context);
    final maxDialogHeight = (media.size.height - media.viewInsets.bottom) * 0.90;
    final displayCity = req.getDisplayCity(_problemService.allPatients);
    final displayPincode = req.getDisplayPincode(_problemService.allPatients);
    final fullLocationText = [
      if (displayCity.trim().isNotEmpty) displayCity.trim(),
      if (displayPincode.trim().isNotEmpty) 'PIN: ${displayPincode.trim()}',
      if (req.state.trim().isNotEmpty) req.state.trim(),
    ].join(' • ');

    bool isShowingNearestFallback = false;
    final filteredDoctors = _computeFilteredDoctors(
      setFallbackFlag: (val) => isShowingNearestFallback = val,
    );
    if (_selectedDoctor == null && filteredDoctors.isNotEmpty) {
      _selectedDoctor = filteredDoctors.first;
    }

    final clinicName = _selectedClinic?.clinicName.trim().isNotEmpty == true
        ? _selectedClinic!.clinicName.trim()
        : (_selectedDoctor?.clinicName.trim() ?? 'Partner Clinic');
    final clinicAddr = _selectedClinic?.displayAddress.trim().isNotEmpty == true
        ? _selectedClinic!.displayAddress.trim()
        : ((_selectedDoctor?.clinicAddress.trim().isNotEmpty == true)
            ? _selectedDoctor!.clinicAddress.trim()
            : 'Address not specified');
    final prefSlotLine = (_selectedTimeSlot != null && _selectedTimeSlot!.trim().isNotEmpty)
        ? '${_formatYmd(_selectedSlotDate)} at ${_selectedTimeSlot!.trim()} ($_selectedConsultationMode)'
        : 'To be scheduled by receiving doctor/clinic';

    final waPreview = 'GS HEALTH Referral Request\n\n'
        'Patient: ${req.patientName}\n'
        'Specialist Doctor: ${_selectedDoctor?.name ?? 'TBD'}\n'
        'Specialty: ${_selectedDoctor?.specialty ?? req.problemCategory}\n'
        'Clinic: $clinicName\n'
        'Clinic Address: $clinicAddr\n'
        'Preferred Slot: $prefSlotLine\n'
        'Status: Pending Doctor Acceptance';

    return Dialog(
      key: const Key('doctor_assignment_wizard_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      backgroundColor: Colors.white,
      elevation: 16,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 620,
            maxHeight: maxDialogHeight.clamp(380.0, 860.0),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header ──
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppTheme.gsNavy.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.person_add_alt_1_rounded, color: AppTheme.gsNavy, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Doctor Assignment Wizard • ${req.patientName}',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: AppTheme.textDark),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Ticket ${req.id} • ${req.problemCategory}',
                            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('wizard_close_button'),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted, size: 20),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),

              // ── Responsive 4-Step Indicator Pipeline ──
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Container(
                  key: const Key('wizard_four_step_bar'),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      _buildStepTab(1, 'Patient'),
                      const SizedBox(width: 4),
                      _buildStepTab(2, 'Clinic/Dr'),
                      const SizedBox(width: 4),
                      _buildStepTab(3, 'Date/Time'),
                      const SizedBox(width: 4),
                      _buildStepTab(4, 'Dispatch'),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),

              // ── Scrollable Step Content ──
              Expanded(
                child: SingleChildScrollView(
                  key: Key('wizard_step_${_currentStep}_scroll'),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: _currentStep == 1
                      ? _buildStep1Patient(req, fullLocationText)
                      : _currentStep == 2
                          ? _buildStep2ClinicAndDoctor(req, fullLocationText, filteredDoctors, isShowingNearestFallback)
                          : _currentStep == 3
                              ? _buildStep3DateAndTime(clinicName)
                              : _buildStep4ReviewAndDispatch(
                                  req,
                                  fullLocationText,
                                  clinicName,
                                  clinicAddr,
                                  prefSlotLine,
                                  waPreview,
                                ),
                ),
              ),

              // ── Non-Overlapping Sticky Footer Action Bar ──
              Container(
                key: const Key('wizard_footer_bar'),
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(22)),
                ),
                child: _buildFooterActions(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepTab(int step, String label) {
    final isActive = _currentStep == step;
    final isDone = _currentStep > step;
    return Expanded(
      child: InkWell(
        onTap: step < _currentStep ? () => setState(() => _currentStep = step) : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          decoration: BoxDecoration(
            color: isActive
                ? AppTheme.gsNavy
                : (isDone ? const Color(0xFFECFDF5) : Colors.transparent),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isDone ? '✓ $step' : '$step',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: isActive
                      ? Colors.white
                      : (isDone ? const Color(0xFF047857) : AppTheme.textMuted),
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: isActive
                      ? Colors.white
                      : (isDone ? const Color(0xFF047857) : AppTheme.textDark),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── STEP 1: PATIENT ──
  Widget _buildStep1Patient(PatientConsultationRequest req, String fullLocationText) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    'Patient: ${req.patientName}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: AppTheme.textDark),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0x14FE3434),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Severity: ${req.severity}',
                      style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppTheme.gsRed),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _infoIconRow(Icons.phone_outlined, 'Contact: ${req.patientPhone.isNotEmpty ? req.patientPhone : 'Not provided'}'),
              const SizedBox(height: 6),
              _infoIconRow(
                Icons.location_on_outlined,
                'Location: ${fullLocationText.isNotEmpty ? fullLocationText : 'Location not specified'}',
              ),
              const SizedBox(height: 6),
              _infoIconRow(Icons.medical_information_outlined, 'Category: ${req.problemCategory}'),
            ],
          ),
        ),
        if (req.preferredDoctorName != null && req.preferredDoctorName!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0x14FE3434),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x40FE3434)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.recommend_rounded, color: AppTheme.gsRed, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Patient Referral Preference: ${req.preferredDoctorName}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppTheme.gsRed),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        const Text(
          'Reported Symptoms & Notes',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AppTheme.textDark),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Text(
            req.problemDescription.isNotEmpty ? req.problemDescription : 'No clinical description provided.',
            style: const TextStyle(fontSize: 12.5, color: AppTheme.textMedium, height: 1.45),
          ),
        ),
      ],
    );
  }

  Widget _infoIconRow(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 15, color: AppTheme.gsNavy),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textDark, height: 1.3),
          ),
        ),
      ],
    );
  }

  // ── STEP 2: CLINIC & DOCTOR ──
  Widget _buildStep2ClinicAndDoctor(
    PatientConsultationRequest req,
    String fullLocationText,
    List<DoctorModel> filteredDoctors,
    bool isShowingNearestFallback,
  ) {
    final clinics = _problemService.allClinics;
    final hasAnyLocationFilter = _stateFilterController.text.isNotEmpty ||
        _cityFilterController.text.isNotEmpty ||
        _pincodeFilterController.text.isNotEmpty ||
        _remoteFilteredDoctors != null ||
        _selectedClinic != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Full non-truncated Patient Location Context Banner
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.gsNavy.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.my_location_rounded, size: 16, color: AppTheme.gsNavy),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Patient Location (Priority Ranked)',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                fullLocationText.isNotEmpty ? fullLocationText : 'Location not specified',
                key: const Key('wizard_patient_full_location'),
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Full-width Search Bar (not squeezed!)
        TextField(
          key: const Key('wizard_doctor_search_field'),
          onChanged: (val) => setState(() => _searchKeyword = val),
          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            hintText: 'Search doctor, specialty, clinic, or pincode...',
            hintStyle: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
            prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.gsNavy),
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
          ),
        ),
        const SizedBox(height: 8),

        // Clinic Selector Chips (Step 2 Clinic -> Associated Doctors)
        if (clinics.isNotEmpty) ...[
          const Text('Filter by Clinic', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textDark)),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: const Key('wizard_clinic_chip_all'),
                    label: const Text('All Clinics', style: TextStyle(fontSize: 11)),
                    selected: _selectedClinic == null,
                    selectedColor: AppTheme.gsNavy,
                    labelStyle: TextStyle(
                      color: _selectedClinic == null ? Colors.white : AppTheme.textDark,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => setState(() => _selectedClinic = null),
                  ),
                ),
                ...clinics.map((c) {
                  final sel = _selectedClinic?.id == c.id;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: Key('wizard_clinic_chip_${c.id}'),
                      label: Text(c.clinicName, style: const TextStyle(fontSize: 11)),
                      selected: sel,
                      selectedColor: AppTheme.gsNavy,
                      labelStyle: TextStyle(
                        color: sel ? Colors.white : AppTheme.textDark,
                        fontWeight: FontWeight.w600,
                      ),
                      onSelected: (_) => setState(() {
                        _selectedClinic = sel ? null : c;
                        if (_selectedClinic != null && _selectedDoctor != null) {
                          final sameClinic = _selectedDoctor!.clinicId == _selectedClinic!.id ||
                              _selectedDoctor!.clinicName.toLowerCase() == _selectedClinic!.clinicName.toLowerCase();
                          if (!sameClinic) {
                            _selectedDoctor = null;
                            _selectedTimeSlot = null;
                          }
                        }
                      }),
                    ),
                  );
                }),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],

        // Clean 2-Row Responsive Location Filter Block (ZERO cramping or clipping!)
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _stateFilterController,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
                decoration: InputDecoration(
                  hintText: 'State',
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _cityFilterController,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
                decoration: InputDecoration(
                  hintText: 'City',
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pincodeFilterController,
                keyboardType: TextInputType.number,
                style: const TextStyle(fontSize: 12.5, color: Color(0xFF0F172A)),
                decoration: InputDecoration(
                  hintText: 'Pincode (6 digits)',
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              key: const Key('wizard_apply_location_filter_btn'),
              onPressed: _isFilteringApi ? null : _applyLocationFilters,
              icon: _isFilteringApi
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.filter_alt_rounded, size: 15),
              label: const Text('Apply', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            if (hasAnyLocationFilter) ...[
              const SizedBox(width: 4),
              IconButton(
                key: const Key('wizard_reset_filters_btn'),
                tooltip: 'Reset Filters',
                onPressed: _resetAllFilters,
                icon: const Icon(Icons.clear_rounded, size: 18, color: AppTheme.gsRed),
              ),
            ],
          ],
        ),
        const SizedBox(height: 8),

        // Specialty & Status Filter Chips (horizontally scrollable, never clipped!)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              ...<String>{
                'All',
                ..._problemService.activeSpecialtyNames,
                'Orthodontics',
                'Endodontics',
                'Periodontics',
              }.map((spec) {
                final sel = _selectedSpecialtyFilter == spec;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(spec, style: const TextStyle(fontSize: 11)),
                    selected: sel,
                    selectedColor: AppTheme.gsNavy.withValues(alpha: 0.14),
                    labelStyle: TextStyle(
                      color: sel ? AppTheme.gsNavy : AppTheme.textDark,
                      fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                    ),
                    onSelected: (v) {
                      if (v) setState(() => _selectedSpecialtyFilter = spec);
                    },
                  ),
                );
              }),
              ...['All Status', 'Available', 'In Consultation'].map((avail) {
                final key = avail == 'All Status' ? 'All' : avail;
                final sel = _selectedAvailabilityFilter == key;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(avail, style: const TextStyle(fontSize: 11)),
                    selected: sel,
                    selectedColor: AppTheme.gsNavy.withValues(alpha: 0.14),
                    labelStyle: TextStyle(
                      color: sel ? AppTheme.gsNavy : AppTheme.textDark,
                      fontWeight: sel ? FontWeight.bold : FontWeight.normal,
                    ),
                    onSelected: (v) {
                      if (v) setState(() => _selectedAvailabilityFilter = key);
                    },
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 10),

        if (isShowingNearestFallback) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0x14FE3434),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0x40FE3434)),
            ),
            child: const Text(
              'No exact match found for the entered location. Showing nearest available doctors:',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.gsRed),
            ),
          ),
        ],

        if (filteredDoctors.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                const Icon(Icons.person_search_rounded, size: 36, color: AppTheme.textMuted),
                const SizedBox(height: 8),
                const Text(
                  'No Doctors Found',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Try adjusting your clinic, specialty, or location filters.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                ),
                if (widget.onRegisterDoctorRequested != null) ...[
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onRegisterDoctorRequested?.call();
                    },
                    icon: const Icon(Icons.person_add_rounded, size: 16),
                    label: const Text('Register Doctor in Location'),
                  ),
                ],
              ],
            ),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: filteredDoctors.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, idx) {
              final doc = filteredDoctors[idx];
              final isSelected = _selectedDoctor?.id == doc.id;
              final badgeLabel = doc.getLocationBadgeText(req.state, req.city, req.pincode);

              return InkWell(
                key: Key('wizard_doctor_card_${doc.id}'),
                onTap: () {
                  setState(() {
                    _selectedDoctor = doc;
                    _selectedTimeSlot = null;
                    _slotConflictWarning = null;
                    _selectedConsultationMode = doc.supportsInPersonConsultation ? 'In-Person' : 'Online';
                    _syncClinicFromDoctor(doc);
                  });
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: isSelected ? AppTheme.gsNavy.withValues(alpha: 0.06) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                      width: isSelected ? 1.8 : 1,
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                        color: isSelected ? AppTheme.gsNavy : const Color(0xFF94A3B8),
                        size: 20,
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
                                    doc.name.isNotEmpty ? doc.name : 'Dr. Specialist',
                                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: AppTheme.textDark),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: doc.isAvailable ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    doc.status,
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: doc.isAvailable ? const Color(0xFF047857) : AppTheme.gsRed,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                _miniBadge('${doc.specialty}${doc.qualification.isNotEmpty ? ' • ${doc.qualification}' : ''}', AppTheme.gsNavy),
                                _miniBadge(badgeLabel, const Color(0xFF475569)),
                              ],
                            ),
                            const SizedBox(height: 5),
                            Text(
                              [
                                if (doc.clinicName.trim().isNotEmpty) doc.clinicName.trim(),
                                if (doc.city.trim().isNotEmpty) doc.city.trim(),
                                if (doc.pincode.trim().isNotEmpty) 'PIN ${doc.pincode.trim()}',
                              ].join(' • '),
                              style: const TextStyle(fontSize: 11.5, color: AppTheme.textMedium),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _miniBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }

  // ── STEP 3: DATE & TIME ──
  Widget _buildStep3DateAndTime(String clinicName) {
    if (_selectedDoctor == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Text('Please go back to Step 2 and select a doctor first.'),
        ),
      );
    }
    return ReferralSlotSelectorPanel(
      key: _slotPanelKey,
      doctor: _selectedDoctor!,
      clinicNameOverride: clinicName,
      selectedDate: _selectedSlotDate,
      selectedTimeSlot: _selectedTimeSlot,
      consultationMode: _selectedConsultationMode,
      slotConflictWarning: _slotConflictWarning,
      availabilityLoader: widget.availabilityLoader,
      blockedDatesLoader: widget.blockedDatesLoader,
      onDateChanged: (d) => setState(() {
        _selectedSlotDate = d;
        _selectedTimeSlot = null;
        _slotConflictWarning = null;
      }),
      onTimeSlotChanged: (slot) => setState(() {
        _selectedTimeSlot = slot;
        if (slot != null) _slotConflictWarning = null;
      }),
      onConsultationModeChanged: (mode) => setState(() {
        _selectedConsultationMode = mode;
        _selectedTimeSlot = null;
        _slotConflictWarning = null;
      }),
    );
  }

  // ── STEP 4: REVIEW & DISPATCH ──
  Widget _buildStep4ReviewAndDispatch(
    PatientConsultationRequest req,
    String fullLocationText,
    String clinicName,
    String clinicAddr,
    String prefSlotLine,
    String waPreview,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTheme.gsNavy.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Referral & Appointment Request Summary',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: AppTheme.gsNavy),
              ),
              const SizedBox(height: 10),
              _summaryRow('Patient', '${req.patientName} (${req.patientPhone})'),
              if (fullLocationText.isNotEmpty) _summaryRow('Patient Location', fullLocationText),
              _summaryRow('Selected Doctor', '${_selectedDoctor?.name ?? ''} (${_selectedDoctor?.specialty ?? ''})'),
              _summaryRow('Clinic', clinicName),
              _summaryRow('Clinic Address', clinicAddr),
              _summaryRow('Preferred Slot', prefSlotLine),
              const SizedBox(height: 6),
              const Text(
                'Note: Sending this request creates a Pending referral with the preferred slot. The appointment is confirmed once the receiving doctor/clinic accepts.',
                style: TextStyle(fontSize: 11, color: AppTheme.textMuted, height: 1.35),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Quick Edit Controls (Edit Selected Doctor / Change Date & Time)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('wizard_edit_doctor_btn'),
              onPressed: () => setState(() => _currentStep = 2),
              icon: const Icon(Icons.edit_rounded, size: 15),
              label: const Text('Edit Selected Doctor', style: TextStyle(fontSize: 12)),
            ),
            OutlinedButton.icon(
              key: const Key('wizard_change_slot_btn'),
              onPressed: () => setState(() => _currentStep = 3),
              icon: const Icon(Icons.schedule_rounded, size: 15),
              label: const Text('Change Date & Time', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 12),

        const Text(
          'Clinical Guidance / Referral Note',
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: AppTheme.textDark),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _adminNotesController,
          maxLines: 2,
          style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: const EdgeInsets.all(10),
          ),
        ),
        const SizedBox(height: 8),

        CheckboxListTile(
          value: _sendWhatsAppConsent,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(
            'Trigger WhatsApp notification via secure backend (patient consent granted)',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          onChanged: (v) => setState(() => _sendWhatsAppConsent = v ?? false),
        ),

        // Backend WhatsApp Notification Preview (non-sensitive summary only)
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFCBD5E1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: const BoxDecoration(
                  color: AppTheme.gsNavy,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(11)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.chat_bubble_outline_rounded, color: Colors.white, size: 15),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'WhatsApp Notification Preview',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11.5),
                      ),
                    ),
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: waPreview));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Preview copied to clipboard'), duration: Duration(seconds: 2)),
                        );
                      },
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.copy_rounded, color: Colors.white, size: 13),
                          SizedBox(width: 4),
                          Text('Copy', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(waPreview, style: const TextStyle(fontSize: 11.5, color: AppTheme.textDark, height: 1.4)),
              ),
            ],
          ),
        ),

        if (_dispatchError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.gsRed.withValues(alpha: 0.35)),
            ),
            child: Text(_dispatchError!, style: const TextStyle(fontSize: 12, color: AppTheme.gsRed)),
          ),
        ],
      ],
    );
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text('$label:', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textMuted)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textDark)),
          ),
        ],
      ),
    );
  }

  // ── NON-OVERLAPPING STICKY FOOTER ACTIONS ──
  Widget _buildFooterActions() {
    if (_currentStep == 1) {
      return Row(
        children: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              key: const Key('wizard_step1_next_btn'),
              onPressed: () => setState(() => _currentStep = 2),
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: const Text(
                'Next: Clinic & Doctor',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      );
    }

    if (_currentStep == 2) {
      return Row(
        children: [
          OutlinedButton(
            key: const Key('wizard_step2_back_btn'),
            onPressed: () => setState(() => _currentStep = 1),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Back'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              key: const Key('wizard_step2_next_btn'),
              onPressed: _selectedDoctor == null
                  ? null
                  : () => setState(() => _currentStep = 3),
              icon: const Icon(Icons.schedule_rounded, size: 16),
              label: const Text(
                'Next: Date & Time',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      );
    }

    if (_currentStep == 3) {
      return Row(
        children: [
          OutlinedButton(
            key: const Key('wizard_step3_back_btn'),
            onPressed: () => setState(() => _currentStep = 2),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Back'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              key: const Key('wizard_step3_next_btn'),
              onPressed: _handleProceedToReview,
              icon: const Icon(Icons.arrow_forward_rounded, size: 16),
              label: const Text(
                'Next: Review & Dispatch',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      );
    }

    // Step 4 Footer: Cancel / Back + Send Referral Request
    return Row(
      children: [
        OutlinedButton(
          key: const Key('wizard_step4_cancel_btn'),
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ElevatedButton.icon(
            key: const Key('wizard_send_referral_btn'),
            onPressed: _isSubmitting ? null : _handleSendReferralDispatch,
            icon: _isSubmitting
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.send_rounded, size: 16),
            label: Text(
              _isSubmitting ? 'Sending...' : 'Send Referral Request',
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsNavy,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ),
      ],
    );
  }
}
