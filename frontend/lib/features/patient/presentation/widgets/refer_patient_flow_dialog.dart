import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/utils/appointment_whatsapp_helper.dart';
import '../../../../core/utils/selection_toggle_helper.dart';
import '../screens/refer_a_friend_screen.dart';

class ReferPatientFlowDialog extends StatefulWidget {
  final VoidCallback? onViewMyReferrals;
  final bool isDentistMode;
  final PatientProfile? preselectedPatient;

  const ReferPatientFlowDialog({
    super.key,
    this.onViewMyReferrals,
    this.isDentistMode = false,
    this.preselectedPatient,
  });

  static Future<void> show(
    BuildContext context, {
    VoidCallback? onViewMyReferrals,
    bool isDentistMode = false,
    PatientProfile? preselectedPatient,
  }) {
    if (!isDentistMode && preselectedPatient == null) {
      return Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const ReferAFriendScreen(),
        ),
      );
    }
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ReferPatientFlowDialog(
        onViewMyReferrals: onViewMyReferrals,
        isDentistMode: isDentistMode,
        preselectedPatient: preselectedPatient,
      ),
    );
  }

  @override
  State<ReferPatientFlowDialog> createState() => _ReferPatientFlowDialogState();
}

class _ReferPatientFlowDialogState extends State<ReferPatientFlowDialog> {
  final PatientProblemService _patientService = PatientProblemService();
  int _currentStep =
      1; // 1: Select (Patient/Doctor), 2: Next Step, 3: Confirm, 4: Success

  // Dentist Mode specific state
  List<PatientProfile> _associatedPatients = [];
  PatientProfile? _selectedPatient;
  String _patientSearchQuery = '';
  bool _isManualPatientEntry = false;

  // Step 1 / 2: Doctor Selection State
  DoctorModel? _selectedDoctor;
  String _doctorSearchQuery = '';
  String _selectedSpecialtyFilter = 'All';
  String _selectedCityFilter = 'All';
  String _selectedLanguageFilter = 'All';

  // Step 2 / 3: Referred Patient Details Form
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _mobileController = TextEditingController();
  final _ageController = TextEditingController();
  final _cityController = TextEditingController();
  final _pincodeController = TextEditingController();
  final _locationController = TextEditingController();
  final _complaintController = TextEditingController();

  String _gender = 'Female';
  String _requiredSpecialist = '';
  bool _isCheckingMobile = false;
  bool _isMobileRegistered = false;
  String? _matchedPatientName;

  // Step 3 & 4: Submission State
  bool _isSubmitting = false;
  String? _submissionErrorMessage;
  PatientReferral? _createdReferral;

  List<String> get _specialtyOptions =>
      MedicalSpecialtyModel.buildCanonicalDoctorSpecialties(
        activeSpecialtyNames: _patientService.activeSpecialtyNames,
        extraSpecialties: const [
          'Cosmetic Dentistry',
          'Dental Implants',
          'Oral Medicine & Radiology',
        ],
      );

  final List<String> _genderOptions = const ['Female', 'Male', 'Other'];

  @override
  void initState() {
    super.initState();
    _patientService.syncAllDataFromApi();
    if (widget.isDentistMode) {
      _loadDentistAssociatedPatients();
      _patientService.syncDoctorOwnedPatientsFromApi().then((_) {
        if (!mounted) return;
        setState(() {
          _associatedPatients = _patientService.getDentistAssociatedPatients();
        });
      });
    }
  }

  void _loadDentistAssociatedPatients() {
    _associatedPatients = _patientService.getDentistAssociatedPatients();
    if (widget.preselectedPatient != null) {
      _selectPatient(widget.preselectedPatient!);
    } else if (_associatedPatients.isNotEmpty) {
      _selectPatient(_associatedPatients.first);
    }
  }

  void _selectPatient(PatientProfile patient) {
    final next = SelectionToggleHelper.toggleSingle<PatientProfile>(
      current: _selectedPatient,
      tapped: patient,
      idOf: (p) => p.id.trim().isNotEmpty ? p.id : p.phone,
    );
    if (next == null) {
      setState(() {
        _selectedPatient = null;
        _nameController.clear();
        _mobileController.clear();
        _ageController.clear();
        _isMobileRegistered = false;
      });
      return;
    }
    setState(() {
      _selectedPatient = next;
      _isManualPatientEntry = false;
      _nameController.text = patient.name;
      final cleanPhone = patient.phone.replaceAll(RegExp(r'[^0-9]'), '');
      _mobileController.text = cleanPhone.length >= 10
          ? cleanPhone.substring(cleanPhone.length - 10)
          : cleanPhone;
      _ageController.text = patient.age.isNotEmpty ? patient.age : '28';
      _gender =
          _genderOptions.contains(patient.gender) ? patient.gender : 'Female';
      _cityController.text =
          patient.city.isNotEmpty ? patient.city : 'Hyderabad';
      _pincodeController.text = patient.pincode;
      _locationController.text =
          patient.address.isNotEmpty ? patient.address : patient.city;
      if (patient.emergencyContact.isNotEmpty &&
          patient.emergencyContact.length > 3) {
        _complaintController.text = patient.emergencyContact;
        if (_specialtyOptions.contains(patient.emergencyContact)) {
          _requiredSpecialist = patient.emergencyContact;
        }
      }
      _isMobileRegistered = true;
      _matchedPatientName = patient.name;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _mobileController.dispose();
    _ageController.dispose();
    _cityController.dispose();
    _pincodeController.dispose();
    _locationController.dispose();
    _complaintController.dispose();
    super.dispose();
  }

  Future<void> _checkMobileNumber(String value) async {
    final clean = value.replaceAll(RegExp(r'[^0-9]'), '');
    if (clean.length == 10) {
      setState(() => _isCheckingMobile = true);
      try {
        final res = await ApiService().checkPatientExistsByMobile(clean);
        if (mounted) {
          setState(() {
            _isCheckingMobile = false;
            _isMobileRegistered = res['exists'] == true;
            if (_isMobileRegistered && res['patient'] != null) {
              _matchedPatientName = res['patient']['name']?.toString();
            } else {
              _matchedPatientName = null;
            }
          });
        }
      } catch (_) {
        if (mounted) setState(() => _isCheckingMobile = false);
      }
    } else {
      if (_isMobileRegistered || _matchedPatientName != null) {
        setState(() {
          _isMobileRegistered = false;
          _matchedPatientName = null;
        });
      }
    }
  }

  Future<void> _submitReferral() async {
    if (_selectedDoctor == null) return;
    setState(() {
      _isSubmitting = true;
      _submissionErrorMessage = null;
    });

    final currentDoc = _patientService.currentDoctor;
    final referrerId = widget.isDentistMode
        ? (currentDoc != null && currentDoc.id.isNotEmpty
            ? (currentDoc.userId.isNotEmpty ? currentDoc.userId : currentDoc.id)
            : null)
        : null;

    if (widget.isDentistMode &&
        _selectedPatient == null &&
        !_isManualPatientEntry) {
      setState(() {
        _isSubmitting = false;
        _submissionErrorMessage =
            'Please select a patient or choose "Add New Patient" to enter details.';
      });
      return;
    }
    if (widget.isDentistMode && _isManualPatientEntry) {
      final cleanDigits = _mobileController.text.replaceAll(RegExp(r'\D'), '');
      if (_nameController.text.trim().length < 2 || cleanDigits.length != 10) {
        setState(() {
          _isSubmitting = false;
          _submissionErrorMessage =
              'Please enter a valid patient name and 10-digit mobile number.';
        });
        return;
      }
    }

    final res = await _patientService.submitPatientReferral(
      referredPatientId: _selectedPatient?.id,
      referredPatientName: _nameController.text.trim(),
      referredPatientMobile: _mobileController.text.trim(),
      referredPatientAge: _ageController.text.trim(),
      referredPatientGender: _gender,
      referredPatientCity: _cityController.text.trim(),
      referredPatientPincode: _pincodeController.text.trim(),
      referredPatientLocation: _locationController.text.trim().isNotEmpty
          ? _locationController.text.trim()
          : _cityController.text.trim(),
      requiredSpecialist: _selectedDoctor != null
          ? _selectedDoctor!.specialty.trim()
          : _requiredSpecialist.trim(),
      clinicalComplaint: _complaintController.text.trim().isNotEmpty
          ? _complaintController.text.trim()
          : 'Specialist consultation and medical evaluation',
      doctorId: _selectedDoctor!.id,
      referrerPatientId: referrerId,
      doctorName: _selectedDoctor?.name,
      doctorClinicName: _selectedDoctor?.clinicName,
      doctorLocation: _selectedDoctor?.clinicAddress,
      doctorCity: _selectedDoctor?.city,
      doctorPincode: _selectedDoctor?.pincode,
      doctorPhone: _selectedDoctor?.phone,
    );

    if (!mounted) return;

    if (res['success'] == true) {
      final refJson = res['referral'];
      PatientReferral? ref;
      if (refJson != null) {
        try {
          ref = PatientReferral.fromJson(Map<String, dynamic>.from(refJson));
        } catch (_) {}
      }
      setState(() {
        _isSubmitting = false;
        _createdReferral =
            ref ?? _patientService.myCreatedPatientReferrals.firstOrNull;
        _currentStep = 4;
      });
    } else {
      setState(() {
        _isSubmitting = false;
        _submissionErrorMessage =
            res['message'] ?? 'Failed to submit referral. Please try again.';
      });
    }
  }

  bool get _isPatientMode => !widget.isDentistMode;
  String _tr(String key, String fallback) =>
      _isPatientMode ? PatientLocaleService().t(key) : fallback;

  @override
  Widget build(BuildContext context) {
    if (_isPatientMode) {
      return PatientLocaleScope(
        child: Builder(builder: (ctx) => _buildContent(ctx)),
      );
    }
    return _buildContent(context);
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const primaryColor = Color(0xFFFE3434);

    final mq = MediaQuery.of(context);
    final kbBottom = mq.viewInsets.bottom;
    final availHeight =
        (mq.size.height - kbBottom).clamp(320.0, mq.size.height * 0.92);
    return Container(
      margin: EdgeInsets.only(bottom: kbBottom),
      height: availHeight,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 20,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            // Header Handle
            Container(
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              width: 48,
              height: 5,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(10),
              ),
            ),

            // Header Row
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: primaryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.person_add_alt_1_rounded,
                        color: primaryColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isDentistMode
                              ? 'Doctor Referral Portal'
                              : 'Refer a Patient',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          widget.isDentistMode
                              ? 'Refer your patient to a verified medical specialist'
                              : 'Connect a patient with a specialized doctor',
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    color: isDark ? Colors.white70 : Colors.black54,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Stepper Progress Indicator
            _buildStepProgressIndicator(isDark, primaryColor),

            const Divider(height: 1, thickness: 1),

            // Main Step Body
            Expanded(
              child: _buildCurrentStepContent(isDark, primaryColor),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepProgressIndicator(bool isDark, Color primaryColor) {
    final steps = widget.isDentistMode
        ? ['Select Patient', 'Select Doctor', 'Referral Details', 'Submitted']
        : ['Select Doctor', 'Patient Info', 'Confirm', 'Submitted'];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: List.generate(steps.length, (index) {
          final stepNum = index + 1;
          final isCompleted = _currentStep > stepNum;
          final isCurrent = _currentStep == stepNum;

          return Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCompleted
                              ? const Color(0xFF012A58)
                              : (isCurrent
                                  ? primaryColor
                                  : (isDark ? Colors.white12 : Colors.black12)),
                        ),
                        child: Center(
                          child: isCompleted
                              ? const Icon(Icons.check_rounded,
                                  size: 14, color: Colors.white)
                              : Text(
                                  '$stepNum',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: (isCompleted || isCurrent)
                                        ? Colors.white
                                        : (isDark
                                            ? Colors.white54
                                            : Colors.black54),
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          steps[index],
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight:
                                isCurrent ? FontWeight.bold : FontWeight.normal,
                            color: isCurrent
                                ? (isDark
                                    ? Colors.white
                                    : const Color(0xFF0F172A))
                                : (isDark ? Colors.white38 : Colors.black45),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                if (index < steps.length - 1)
                  Container(
                    width: 16,
                    height: 2,
                    color: isCompleted
                        ? const Color(0xFF012A58)
                        : (isDark ? Colors.white12 : Colors.black12),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }

  Widget _buildCurrentStepContent(bool isDark, Color primaryColor) {
    if (widget.isDentistMode) {
      switch (_currentStep) {
        case 1:
          return _buildDentistStep1SelectPatient(isDark, primaryColor);
        case 2:
          return _buildStep1SelectDoctor(isDark, primaryColor);
        case 3:
          return _buildDentistStep3ConfirmReferral(isDark, primaryColor);
        case 4:
          return _buildStep4Success(isDark, primaryColor);
        default:
          return const SizedBox.shrink();
      }
    } else {
      switch (_currentStep) {
        case 1:
          return _buildStep1SelectDoctor(isDark, primaryColor);
        case 2:
          return _buildStep2PatientDetails(isDark, primaryColor);
        case 3:
          return _buildStep3ConfirmReferral(isDark, primaryColor);
        case 4:
          return _buildStep4Success(isDark, primaryColor);
        default:
          return const SizedBox.shrink();
      }
    }
  }

  // ─────────────────────────────────────────────
  // DENTIST FLOW - STEP 1: SELECT PATIENT
  // ─────────────────────────────────────────────
  Widget _buildDentistStep1SelectPatient(bool isDark, Color primaryColor) {
    final filteredPatients = _associatedPatients.where((p) {
      if (_patientSearchQuery.isNotEmpty) {
        final q = _patientSearchQuery.toLowerCase().trim();
        final cleanDigitsQ = q.replaceAll(RegExp(r'\D'), '');
        final cleanPhone = p.phone.replaceAll(RegExp(r'\D'), '');
        final matchName = p.name.toLowerCase().contains(q);
        final matchCity = p.city.toLowerCase().contains(q);
        final matchPhone =
            (cleanDigitsQ.isNotEmpty && cleanPhone.contains(cleanDigitsQ)) ||
                p.phone.toLowerCase().contains(q);
        if (!matchName && !matchCity && !matchPhone) return false;
      }
      return true;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _isManualPatientEntry
                          ? 'Enter Patient Details'
                          : 'Select Associated Patient',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _isManualPatientEntry
                          ? 'Enter the details of the walk-in or new patient to refer.'
                          : 'Select a patient from your clinic directory or enter new details.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
              if (_isManualPatientEntry)
                TextButton.icon(
                  onPressed: () =>
                      setState(() => _isManualPatientEntry = false),
                  icon: const Icon(Icons.list_alt_rounded, size: 16),
                  label: const Text('My Patients',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
            ],
          ),
        ),

        if (_isManualPatientEntry) ...[
          // Manual Patient Entry Form View
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildFieldLabel('Patient Name', isDark, isRequired: true),
                    TextFormField(
                      controller: _nameController,
                      style: TextStyle(
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500),
                      cursorColor: primaryColor,
                      decoration: _inputDecoration(
                          'Enter full name of the patient', isDark),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Patient Name is required';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 14),
                    _buildFieldLabel('Mobile Number', isDark, isRequired: true),
                    TextFormField(
                      controller: _mobileController,
                      style: TextStyle(
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500),
                      cursorColor: primaryColor,
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      onChanged: _checkMobileNumber,
                      decoration:
                          _inputDecoration('10-digit mobile number', isDark)
                              .copyWith(
                        counterText: '',
                        prefixText: '+91 ',
                        prefixStyle: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white70 : Colors.black87),
                        suffixIcon: _isCheckingMobile
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2)),
                              )
                            : (_isMobileRegistered
                                ? const Padding(
                                    padding: EdgeInsets.only(right: 12),
                                    child: Icon(Icons.verified_rounded,
                                        color: Color(0xFF012A58), size: 20),
                                  )
                                : null),
                      ),
                      validator: (val) {
                        if (val == null || val.trim().isEmpty) {
                          return 'Mobile number is required';
                        }
                        final clean = val.replaceAll(RegExp(r'[^0-9]'), '');
                        if (clean.length != 10) {
                          return 'Please enter a valid 10-digit mobile number';
                        }
                        return null;
                      },
                    ),
                    if (_isMobileRegistered)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, left: 4),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_outline_rounded,
                                color: Color(0xFF012A58), size: 14),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                _matchedPatientName != null
                                    ? 'Registered patient: $_matchedPatientName (Will link directly)'
                                    : 'Existing GS HEALTH patient (Will link directly)',
                                style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF012A58),
                                    fontWeight: FontWeight.w600),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildFieldLabel('Age', isDark,
                                  isRequired: false),
                              TextFormField(
                                controller: _ageController,
                                style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500),
                                cursorColor: primaryColor,
                                keyboardType: TextInputType.number,
                                maxLength: 3,
                                decoration: _inputDecoration('e.g. 28', isDark)
                                    .copyWith(counterText: ''),
                                validator: (val) {
                                  if (val == null || val.trim().isEmpty) {
                                    return null;
                                  }
                                  final n = int.tryParse(val.trim());
                                  if (n == null || n <= 0 || n > 120) {
                                    return 'Invalid age';
                                  }
                                  return null;
                                },
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 3,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildFieldLabel('Gender', isDark,
                                  isRequired: false),
                              DropdownButtonFormField<String>(
                                initialValue: _gender,
                                dropdownColor: isDark
                                    ? const Color(0xFF1E293B)
                                    : Colors.white,
                                decoration: _inputDecoration('Select', isDark),
                                items: _genderOptions
                                    .map((g) => DropdownMenuItem(
                                        value: g, child: Text(g)))
                                    .toList(),
                                onChanged: (val) =>
                                    setState(() => _gender = val ?? 'Female'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _buildFieldLabel('City', isDark, isRequired: false),
                    TextFormField(
                      controller: _cityController,
                      style: TextStyle(
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500),
                      cursorColor: primaryColor,
                      decoration: _inputDecoration('e.g. Hyderabad', isDark),
                      validator: (val) => null,
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
          ),
        ] else ...[
          // Search Bar for Associated Patients
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              onChanged: (val) => setState(() => _patientSearchQuery = val),
              style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500),
              cursorColor: primaryColor,
              decoration: InputDecoration(
                hintText: 'Search patient by name, contact number, or city...',
                hintStyle: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white38 : Colors.black38),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 20, color: primaryColor),
                suffixIcon: _patientSearchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded, size: 18),
                        onPressed: () =>
                            setState(() => _patientSearchQuery = ''),
                      )
                    : null,
                filled: true,
                fillColor:
                    isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          // Associated Patients List (Doctors may ONLY select their own associated patients)
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              children: [
                // "+ Add New Patient" Card — available for BOTH Doctor and Patient referral flows
                Container(
                  key: const Key('refer_flow_add_new_patient_card'),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0x14012A58),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: const Color(0xFF012A58).withValues(alpha: 0.4),
                        width: 1.5),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      setState(() {
                        _isManualPatientEntry = true;
                        _selectedPatient = null;
                        _nameController.clear();
                        _mobileController.clear();
                        _ageController.clear();
                        _cityController.clear();
                        _pincodeController.clear();
                        _locationController.clear();
                        _complaintController.clear();
                        _isMobileRegistered = false;
                        _matchedPatientName = null;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF012A58)
                                  .withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.person_add_alt_1_rounded,
                                color: Color(0xFF012A58), size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '+ Add New Patient',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                                Text(
                                  'Refer a new or walk-in patient not in your directory',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? Colors.white60
                                          : Colors.black54),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.arrow_forward_ios_rounded,
                              size: 14, color: Color(0xFF012A58)),
                        ],
                      ),
                    ),
                  ),
                ),

                if (filteredPatients.isEmpty)
                  Container(
                    margin: const EdgeInsets.symmetric(vertical: 20),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.person_search_rounded,
                            size: 40,
                            color: isDark ? Colors.white24 : Colors.black26),
                        const SizedBox(height: 10),
                        Text(
                          _patientSearchQuery.isNotEmpty
                              ? 'No matching associated patients found'
                              : 'No patients associated with your practice yet',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Tap "+ Add New Patient" above to refer any new patient directly.',
                          style: TextStyle(
                              fontSize: 11,
                              color: isDark ? Colors.white38 : Colors.black45),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else
                  ...filteredPatients.map((patient) {
                    final isSelected = !_isManualPatientEntry &&
                        (_selectedPatient?.id == patient.id ||
                            (_nameController.text.trim() ==
                                    patient.name.trim() &&
                                _mobileController.text.trim() ==
                                    patient.phone
                                        .replaceAll(RegExp(r'[^0-9]'), '')
                                        .trim()));

                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: isDark
                            ? (isSelected
                                ? const Color(0xFF1E293B)
                                : const Color(0xFF012A58))
                            : (isSelected
                                ? const Color(0x14FE3434)
                                : Colors.white),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? primaryColor
                              : (isDark
                                  ? const Color(0xFF334155)
                                  : const Color(0xFFE2E8F0)),
                          width: isSelected ? 2 : 1,
                        ),
                        boxShadow: isSelected
                            ? [
                                BoxShadow(
                                  color: primaryColor.withValues(alpha: 0.12),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                )
                              ]
                            : null,
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => _selectPatient(patient),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Stack(
                                children: [
                                  CircleAvatar(
                                    radius: 24,
                                    backgroundColor:
                                        primaryColor.withValues(alpha: 0.15),
                                    child: Text(
                                      patient.name.isNotEmpty
                                          ? patient.name
                                              .substring(0, 1)
                                              .toUpperCase()
                                          : 'P',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: primaryColor),
                                    ),
                                  ),
                                  if (isSelected)
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: const BoxDecoration(
                                          color: Color(0xFF012A58),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(Icons.check,
                                            size: 12, color: Colors.white),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            patient.name,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: isDark
                                                  ? Colors.white
                                                  : const Color(0xFF0F172A),
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: primaryColor.withValues(
                                                alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            '${patient.age.isNotEmpty ? patient.age : "28"} Yrs • ${patient.gender}',
                                            style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: primaryColor),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Icon(Icons.phone_outlined,
                                            size: 13,
                                            color: isDark
                                                ? Colors.white54
                                                : Colors.black45),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            patient.phone.startsWith('+91')
                                                ? patient.phone
                                                : '+91 ${patient.phone}',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: isDark
                                                    ? Colors.white60
                                                    : Colors.black54),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (patient.city.isNotEmpty ||
                                        patient.address.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Row(
                                        children: [
                                          Icon(Icons.location_on_outlined,
                                              size: 13,
                                              color: isDark
                                                  ? Colors.white54
                                                  : Colors.black45),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(
                                              [
                                                if (patient.address.isNotEmpty)
                                                  patient.address,
                                                if (patient.city.isNotEmpty)
                                                  patient.city,
                                                if (patient.pincode.isNotEmpty)
                                                  patient.pincode,
                                              ].join(', '),
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: isDark
                                                      ? Colors.white60
                                                      : Colors.black54),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],

        // Bottom Action Bar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0))),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: () {
                  if (_isManualPatientEntry) {
                    if (_formKey.currentState?.validate() == true) {
                      setState(() => _currentStep = 2);
                    }
                  } else {
                    if (_nameController.text.trim().isNotEmpty &&
                        _mobileController.text.trim().isNotEmpty) {
                      setState(() => _currentStep = 2);
                    } else if (_associatedPatients.isNotEmpty) {
                      _selectPatient(_associatedPatients.first);
                      setState(() => _currentStep = 2);
                    }
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryColor,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        'Continue to Select Doctor',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: Colors.white),
                      ),
                    ),
                    SizedBox(width: 8),
                    Icon(Icons.arrow_forward_rounded,
                        size: 18, color: Colors.white),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // STEP 1 / 2: SELECT DOCTOR
  // ─────────────────────────────────────────────
  Widget _buildStep1SelectDoctor(bool isDark, Color primaryColor) {
    return AnimatedBuilder(
      animation: _patientService,
      builder: (context, _) {
        final allDoctors = _patientService.availableDoctors;

        final currentDoc = _patientService.currentDoctor;
        final currentDocId = currentDoc?.id ?? '';
        final currentDocUserId = currentDoc?.userId ?? '';
        final currentDocEmail = currentDoc?.email.toLowerCase() ?? '';
        final authUser = Supabase.instance.client.auth.currentUser;
        final authUserId = authUser?.id ?? '';
        final authEmail = authUser?.email?.toLowerCase() ?? '';

        // Extract available filter values (unified master specialities + live doctors)
        final specialties = MedicalSpecialtyModel.sortSpecialtiesAlphabetically(
          <String>[
            'All',
            ..._specialtyOptions,
            ...allDoctors.map((d) => d.specialty).where((s) => s.isNotEmpty),
          ],
          pinFirst: 'All',
        );
        final cities = <String>[
          'All',
          ...allDoctors.map((d) => d.city).where((c) => c.isNotEmpty).toSet()
        ];
        const languages = <String>[
          'All',
          'English',
          'Hindi',
          'Telugu',
          'Tamil',
          'Kannada'
        ];

        // Check if user has entered search criteria (Doctor Name, Phone Number, PIN, or filter)
        final hasSearchCriteria = _doctorSearchQuery.trim().isNotEmpty ||
            _selectedSpecialtyFilter != 'All' ||
            _selectedCityFilter != 'All' ||
            _selectedLanguageFilter != 'All';

        // Apply filters & strictly exclude logged-in dentist to prevent self-referral
        // Doctors are only searched and displayed when search criteria is entered
        final filteredDoctors = !hasSearchCriteria
            ? <DoctorModel>[]
            : allDoctors.where((doc) {
                if (widget.isDentistMode) {
                  if (currentDocId.isNotEmpty && doc.id == currentDocId) {
                    return false;
                  }
                  if (currentDocUserId.isNotEmpty &&
                      (doc.id == currentDocUserId ||
                          doc.userId == currentDocUserId)) {
                    return false;
                  }
                  if (authUserId.isNotEmpty &&
                      (doc.id == authUserId || doc.userId == authUserId)) {
                    return false;
                  }
                  if (currentDocEmail.isNotEmpty &&
                      doc.email.toLowerCase() == currentDocEmail) {
                    return false;
                  }
                  if (authEmail.isNotEmpty &&
                      doc.email.toLowerCase() == authEmail) {
                    return false;
                  }
                }
                if (_selectedSpecialtyFilter != 'All' &&
                    !doc.specialty
                        .toLowerCase()
                        .contains(_selectedSpecialtyFilter.toLowerCase())) {
                  return false;
                }
                if (_selectedCityFilter != 'All' &&
                    !doc.city
                        .toLowerCase()
                        .contains(_selectedCityFilter.toLowerCase())) {
                  return false;
                }
                if (_selectedLanguageFilter != 'All' &&
                    !doc.languages.any((l) =>
                        l.toLowerCase() ==
                        _selectedLanguageFilter.toLowerCase())) {
                  return false;
                }
                if (_doctorSearchQuery.trim().isNotEmpty) {
                  final q = _doctorSearchQuery.toLowerCase().trim();
                  final cleanDigitsQ = q.replaceAll(RegExp(r'\D'), '');
                  final cleanDocPhone = doc.phone.replaceAll(RegExp(r'\D'), '');
                  final matchName = doc.name.toLowerCase().contains(q);
                  final matchSpec = doc.specialty.toLowerCase().contains(q);
                  final matchClinic =
                      doc.clinicName.toLowerCase().contains(q) ||
                          doc.clinicAddress.toLowerCase().contains(q);
                  final matchCity = doc.city.toLowerCase().contains(q);
                  final matchPincode = doc.pincode.contains(q);
                  final matchPhone = (cleanDigitsQ.isNotEmpty &&
                          cleanDocPhone.contains(cleanDigitsQ)) ||
                      doc.phone.toLowerCase().contains(q);
                  if (!matchName &&
                      !matchSpec &&
                      !matchClinic &&
                      !matchCity &&
                      !matchPincode &&
                      !matchPhone) {
                    return false;
                  }
                }
                return true;
              }).toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.isDentistMode
                              ? 'Select Receiving Specialist'
                              : 'Select Doctor',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.isDentistMode
                              ? 'Search and select the specialized doctor you want to refer the patient to.'
                              : 'Search and select the doctor you want to refer the patient to.',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Search Bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                onChanged: (val) => setState(() => _doctorSearchQuery = val),
                style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500),
                cursorColor: primaryColor,
                decoration: InputDecoration(
                  hintText: widget.isDentistMode
                      ? 'Search specialist by doctor name, speciality, or clinic'
                      : 'Search doctor, contact number, specialty, clinic, city or pincode...',
                  hintStyle: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white38 : Colors.black38),
                  prefixIcon:
                      Icon(Icons.search_rounded, size: 20, color: primaryColor),
                  suffixIcon: _doctorSearchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () =>
                              setState(() => _doctorSearchQuery = ''),
                        )
                      : null,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

            // Filter Chips Bar
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  _buildFilterDropdown(
                    label: 'Specialty',
                    currentValue: _selectedSpecialtyFilter,
                    options: specialties,
                    onChanged: (v) =>
                        setState(() => _selectedSpecialtyFilter = v ?? 'All'),
                    isDark: isDark,
                    primaryColor: primaryColor,
                  ),
                  const SizedBox(width: 8),
                  _buildFilterDropdown(
                    label: 'City',
                    currentValue: _selectedCityFilter,
                    options: cities,
                    onChanged: (v) =>
                        setState(() => _selectedCityFilter = v ?? 'All'),
                    isDark: isDark,
                    primaryColor: primaryColor,
                  ),
                  const SizedBox(width: 8),
                  _buildFilterDropdown(
                    label: 'Language',
                    currentValue: _selectedLanguageFilter,
                    options: languages,
                    onChanged: (v) =>
                        setState(() => _selectedLanguageFilter = v ?? 'All'),
                    isDark: isDark,
                    primaryColor: primaryColor,
                  ),
                ],
              ),
            ),

            const SizedBox(height: 6),

            // Doctors List View
            Expanded(
              child: !hasSearchCriteria
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.search_rounded,
                                size: 48,
                                color:
                                    isDark ? Colors.white24 : Colors.black26),
                            const SizedBox(height: 12),
                            Text(
                              'Doctor Search',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Enter Doctor Name, Phone Number, or PIN code above to view matching doctors.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 12,
                                  color:
                                      isDark ? Colors.white38 : Colors.black38),
                            ),
                          ],
                        ),
                      ),
                    )
                  : filteredDoctors.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.person_search_rounded,
                                    size: 48,
                                    color: isDark
                                        ? Colors.white24
                                        : Colors.black26),
                                const SizedBox(height: 12),
                                Text(
                                  'No matching doctors found',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white60
                                        : Colors.black54,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Try searching with a different Doctor Name, Phone Number, or PIN.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white38
                                          : Colors.black38),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 6),
                          itemCount: filteredDoctors.length,
                          itemBuilder: (ctx, idx) {
                            final doc = filteredDoctors[idx];
                            final isSelected = _selectedDoctor?.id == doc.id;

                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          decoration: BoxDecoration(
                            color: isDark
                                ? (isSelected ? const Color(0xFF1E293B) : const Color(0xFF012A58))
                                : (isSelected ? const Color(0x14FE3434) : Colors.white),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected
                                  ? primaryColor
                                  : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                              width: isSelected ? 2 : 1,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: primaryColor.withValues(alpha: 0.12),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    )
                                  ]
                                : null,
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              setState(() {
                                final nextDoc = SelectionToggleHelper.toggleSingle<DoctorModel>(
                                  current: _selectedDoctor,
                                  tapped: doc,
                                  idOf: (d) => d.id.trim().isNotEmpty ? d.id : d.userId,
                                );
                                _selectedDoctor = nextDoc;
                                _requiredSpecialist = nextDoc?.specialty.trim() ?? '';
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Doctor Avatar
                                  Stack(
                                    children: [
                                      CircleAvatar(
                                            radius: 26,
                                            backgroundColor: primaryColor
                                                .withValues(alpha: 0.15),
                                            backgroundImage: doc.photoBytes !=
                                                    null
                                                ? MemoryImage(doc.photoBytes!)
                                                : null,
                                            child: doc.photoBytes == null
                                                ? Text(
                                                    doc.name.isNotEmpty
                                                        ? doc.name
                                                            .replaceAll(
                                                                'Dr. ', '')
                                                            .substring(0, 1)
                                                            .toUpperCase()
                                                        : 'D',
                                                    style: TextStyle(
                                                        fontSize: 18,
                                                        fontWeight:
                                                            FontWeight.bold,
                                                        color: primaryColor),
                                                  )
                                                : null,
                                          ),
                                          if (isSelected)
                                            Positioned(
                                              right: 0,
                                              bottom: 0,
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.all(2),
                                                decoration: const BoxDecoration(
                                                  color: Color(0xFF012A58),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: const Icon(Icons.check,
                                                    size: 12,
                                                    color: Colors.white),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(width: 14),

                                      // Doctor Details
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    doc.name.startsWith('Dr.')
                                                        ? doc.name
                                                        : 'Dr. ${doc.name}',
                                                    style: TextStyle(
                                                      fontSize: 15,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: isDark
                                                          ? Colors.white
                                                          : const Color(
                                                              0xFF0F172A),
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        primaryColor.withValues(
                                                            alpha: 0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                  ),
                                                  child: Text(
                                                    doc.specialty.isNotEmpty
                                                        ? doc.specialty
                                                        : 'Doctor',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: primaryColor,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 4),
                                                IconButton(
                                                  icon: const Icon(
                                                      Icons
                                                          .delete_outline_rounded,
                                                      color: Color(0xFFFE3434),
                                                      size: 18),
                                                  tooltip: 'Delete Doctor',
                                                  padding: EdgeInsets.zero,
                                                  constraints:
                                                      const BoxConstraints(
                                                          minWidth: 28,
                                                          minHeight: 28),
                                                  onPressed: () =>
                                                      _confirmDeleteDoctor(doc),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              children: [
                                                Icon(
                                                    Icons
                                                        .local_hospital_outlined,
                                                    size: 13,
                                                    color: isDark
                                                        ? Colors.white60
                                                        : Colors.black54),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    doc.clinicName.isNotEmpty
                                                        ? doc.clinicName
                                                        : 'GS HEALTH Partner Clinic',
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: isDark
                                                            ? Colors.white70
                                                            : Colors.black87),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            if (doc.phone.isNotEmpty) ...[
                                              Row(
                                                children: [
                                                  Icon(Icons.phone_outlined,
                                                      size: 13,
                                                      color: isDark
                                                          ? Colors.white54
                                                          : Colors.black45),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Text(
                                                      doc.phone
                                                              .startsWith('+91')
                                                          ? doc.phone
                                                          : '+91 ${doc.phone}',
                                                      style: TextStyle(
                                                          fontSize: 12,
                                                          color: isDark
                                                              ? Colors.white60
                                                              : Colors.black54),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                            ],
                                            Row(
                                              children: [
                                                Icon(Icons.location_on_outlined,
                                                    size: 13,
                                                    color: isDark
                                                        ? Colors.white54
                                                        : Colors.black45),
                                                const SizedBox(width: 4),
                                                Expanded(
                                                  child: Text(
                                                    '${doc.city.isNotEmpty ? doc.city : "City"}${doc.pincode.isNotEmpty ? " • ${doc.pincode}" : ""}',
                                                    style: TextStyle(
                                                        fontSize: 12,
                                                        color: isDark
                                                            ? Colors.white60
                                                            : Colors.black54),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 4),
                                            if (doc.languages.isNotEmpty)
                                              Wrap(
                                                spacing: 4,
                                                children: doc.languages
                                                    .take(3)
                                                    .map((l) => Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal: 6,
                                                                  vertical: 2),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: isDark
                                                                ? Colors.white10
                                                                : Colors.black
                                                                    .withValues(
                                                                        alpha:
                                                                            0.05),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        6),
                                                          ),
                                                          child: Text(
                                                            l,
                                                            style: TextStyle(
                                                                fontSize: 10,
                                                                color: isDark
                                                                    ? Colors
                                                                        .white70
                                                                    : Colors
                                                                        .black87),
                                                          ),
                                                        ))
                                                    .toList(),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),

            // Bottom Action Bar
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : Colors.white,
                border: Border(
                    top: BorderSide(
                        color: isDark
                            ? const Color(0xFF1E293B)
                            : const Color(0xFFE2E8F0))),
              ),
              child: SafeArea(
                top: false,
                child: widget.isDentistMode
                    ? Row(
                        children: [
                          OutlinedButton(
                            onPressed: () => setState(() => _currentStep = 1),
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                            ),
                            child: Text(_tr('back_btn', 'Back')),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: SizedBox(
                              height: 48,
                              child: ElevatedButton(
                                onPressed: _selectedDoctor == null
                                    ? null
                                    : () {
                                        setState(() => _currentStep = 3);
                                      },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: primaryColor,
                                  disabledBackgroundColor:
                                      primaryColor.withValues(alpha: 0.4),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text('Continue to Referral Details',
                                        style: TextStyle(
                                            fontSize: 15,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.white)),
                                    SizedBox(width: 8),
                                    Icon(Icons.arrow_forward_rounded,
                                        size: 18, color: Colors.white),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          onPressed: _selectedDoctor == null
                              ? null
                              : () {
                                  setState(() => _currentStep = 2);
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryColor,
                            disabledBackgroundColor:
                                primaryColor.withValues(alpha: 0.4),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text('Continue to Patient Details',
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white)),
                              SizedBox(width: 8),
                              Icon(Icons.arrow_forward_rounded,
                                  size: 18, color: Colors.white),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _confirmDeleteDoctor(DoctorModel doc) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.delete_forever_rounded,
                  color: Color(0xFFFE3434), size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Delete ${doc.name}?',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: Text(
            'Are you sure you want to permanently delete ${doc.name} (${doc.specialty})? This will remove the doctor from the platform directory.',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: Text(_tr('cancel', 'Cancel')),
            ),
            ElevatedButton.icon(
              icon: const Icon(Icons.delete_forever_rounded, size: 16),
              label: const Text('Delete Doctor',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFE3434),
                  foregroundColor: Colors.white),
              onPressed: () async {
                Navigator.of(dialogCtx).pop();
                if (_selectedDoctor?.id == doc.id) {
                  setState(() => _selectedDoctor = null);
                }
                await _patientService.deleteDoctor(doc.id);
                if (mounted) {
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('🗑️ ${doc.name} deleted successfully.'),
                      backgroundColor: const Color(0xFFFE3434),
                    ),
                  );
                }
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildFilterDropdown({
    required String label,
    required String currentValue,
    required List<String> options,
    required ValueChanged<String?> onChanged,
    required bool isDark,
    required Color primaryColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: currentValue != 'All'
            ? primaryColor.withValues(alpha: 0.12)
            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: currentValue != 'All' ? primaryColor : Colors.transparent,
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: options.contains(currentValue) ? currentValue : 'All',
          isDense: true,
          icon: Icon(Icons.arrow_drop_down_rounded,
              size: 18,
              color: currentValue != 'All'
                  ? primaryColor
                  : (isDark ? Colors.white60 : Colors.black54)),
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
            fontSize: 12,
            fontWeight:
                currentValue != 'All' ? FontWeight.bold : FontWeight.normal,
            color: currentValue != 'All'
                ? primaryColor
                : (isDark ? Colors.white70 : Colors.black87),
          ),
          items: options
              .map((opt) => DropdownMenuItem(
                  value: opt, child: Text(opt == 'All' ? '$label: All' : opt)))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // PATIENT FLOW - STEP 2: REFERRED PATIENT DETAILS
  // ─────────────────────────────────────────────
  Widget _buildStep2PatientDetails(bool isDark, Color primaryColor) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _tr('referred_patient_details',
                          'Referred Patient Details'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Enter the details of the patient you want to refer.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFieldLabel('Patient Name', isDark, isRequired: true),
                  TextFormField(
                    controller: _nameController,
                    style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500),
                    cursorColor: primaryColor,
                    decoration: _inputDecoration(
                        'Enter full name of the patient', isDark),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Patient Name is required';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  _buildFieldLabel('Mobile Number', isDark, isRequired: true),
                  TextFormField(
                    controller: _mobileController,
                    style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500),
                    cursorColor: primaryColor,
                    keyboardType: TextInputType.phone,
                    maxLength: 10,
                    onChanged: _checkMobileNumber,
                    decoration:
                        _inputDecoration('10-digit mobile number', isDark)
                            .copyWith(
                      counterText: '',
                      prefixText: '+91 ',
                      prefixStyle: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white70 : Colors.black87),
                      suffixIcon: _isCheckingMobile
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2)),
                            )
                          : (_isMobileRegistered
                              ? const Padding(
                                  padding: EdgeInsets.only(right: 12),
                                  child: Icon(Icons.verified_rounded,
                                      color: Color(0xFF012A58), size: 20),
                                )
                              : null),
                    ),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Mobile number is required';
                      }
                      final clean = val.replaceAll(RegExp(r'[^0-9]'), '');
                      if (clean.length != 10) {
                        return 'Please enter a valid 10-digit mobile number';
                      }
                      return null;
                    },
                  ),
                  if (_isMobileRegistered)
                    Padding(
                      padding: const EdgeInsets.only(top: 4, left: 4),
                      child: Row(
                        children: [
                          const Icon(Icons.check_circle_outline_rounded,
                              color: Color(0xFF012A58), size: 14),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              _matchedPatientName != null
                                  ? 'Registered patient: $_matchedPatientName (Will link directly)'
                                  : 'Existing GS HEALTH patient (Will link directly)',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF012A58),
                                  fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildFieldLabel('Age', isDark, isRequired: false),
                            TextFormField(
                              controller: _ageController,
                              style: TextStyle(
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500),
                              cursorColor: primaryColor,
                              keyboardType: TextInputType.number,
                              maxLength: 3,
                              decoration: _inputDecoration('e.g. 28', isDark)
                                  .copyWith(counterText: ''),
                              validator: (val) {
                                if (val == null || val.trim().isEmpty) {
                                  return null;
                                }
                                final n = int.tryParse(val.trim());
                                if (n == null || n <= 0 || n > 120) {
                                  return 'Invalid age';
                                }
                                return null;
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildFieldLabel('Gender', isDark,
                                isRequired: false),
                            DropdownButtonFormField<String>(
                              initialValue: _gender,
                              dropdownColor: isDark
                                  ? const Color(0xFF1E293B)
                                  : Colors.white,
                              decoration: _inputDecoration('Select', isDark),
                              items: _genderOptions
                                  .map((g) => DropdownMenuItem(
                                      value: g, child: Text(g)))
                                  .toList(),
                              onChanged: (val) =>
                                  setState(() => _gender = val ?? 'Female'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _buildFieldLabel('City', isDark, isRequired: false),
                  TextFormField(
                    controller: _cityController,
                    style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500),
                    cursorColor: primaryColor,
                    decoration: _inputDecoration('e.g. Hyderabad', isDark),
                    validator: (val) => null,
                  ),
                  const SizedBox(height: 14),
                  _buildFieldLabel('Problem', isDark, isRequired: true),
                  TextFormField(
                    controller: _complaintController,
                    style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500),
                    cursorColor: primaryColor,
                    maxLines: 3,
                    decoration: _inputDecoration(
                        'Describe the health concern, symptoms or reason for referral...',
                        isDark),
                    validator: (val) {
                      if (val == null || val.trim().isEmpty) {
                        return 'Please describe the problem';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ),

        // Bottom Action Bar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                OutlinedButton(
                  onPressed: () => setState(() => _currentStep = 1),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                  ),
                  child: Text(_tr('back_btn', 'Back')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () {
                        if (_formKey.currentState?.validate() == true) {
                          setState(() => _currentStep = 3);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(_tr('review_and_confirm', 'Review & Confirm'),
                              style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white)),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward_rounded,
                              size: 18, color: Colors.white),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFieldLabel(String label, bool isDark,
      {bool isRequired = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: RichText(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white70 : const Color(0xFF334155),
          ),
          children: isRequired
              ? const [
                  TextSpan(
                    text: ' *',
                    style: TextStyle(
                        color: Color(0xFFFE3434), fontWeight: FontWeight.bold),
                  )
                ]
              : null,
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint, bool isDark) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
          fontSize: 13, color: isDark ? Colors.white30 : Colors.black38),
      filled: true,
      fillColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFFE3434), width: 1.5),
      ),
    );
  }

  // ─────────────────────────────────────────────
  // STEP 3: CONFIRM REFERRAL (PATIENT MODE)
  // ─────────────────────────────────────────────
  Widget _buildStep3ConfirmReferral(bool isDark, Color primaryColor) {
    final referrerPatient = _patientService.currentPatient;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _tr('confirm_referral', 'Confirm Referral'),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Please verify the details before submitting the referral.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        if (_submissionErrorMessage != null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFE3434).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: const Color(0xFFFE3434).withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded,
                    color: Color(0xFFFE3434), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _submissionErrorMessage!,
                    style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFFFE3434),
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),

        // Summary Cards
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Column(
              children: [
                // Section 1: Referrer
                _buildSummaryCard(
                  title: '1. REFERRER (You)',
                  icon: Icons.person_pin_rounded,
                  color: const Color(0xFFFE3434),
                  isDark: isDark,
                  items: [
                    {
                      'label': 'Name',
                      'value': referrerPatient.name.isNotEmpty
                          ? referrerPatient.name
                          : 'Logged-in Patient'
                    },
                    {
                      'label': 'Phone',
                      'value': referrerPatient.phone.isNotEmpty
                          ? referrerPatient.phone
                          : 'Verified Mobile'
                    },
                    if (referrerPatient.email.isNotEmpty)
                      {'label': 'Email', 'value': referrerPatient.email},
                  ],
                ),
                const SizedBox(height: 12),

                // Section 2: Referred Patient
                _buildSummaryCard(
                  title: '2. REFERRED PATIENT',
                  icon: Icons.person_add_rounded,
                  color: const Color(0xFFFE3434),
                  isDark: isDark,
                  items: [
                    {
                      'label': 'Patient Name',
                      'value': _nameController.text.trim()
                    },
                    {
                      'label': 'Mobile Number',
                      'value': '+91 ${_mobileController.text.trim()}'
                    },
                    {
                      'label': 'Age & Gender',
                      'value': '${_ageController.text.trim()} Years • $_gender'
                    },
                    {'label': 'City', 'value': _cityController.text.trim()},
                    {
                      'label': 'Reason',
                      'value': _complaintController.text.trim().isNotEmpty
                          ? _complaintController.text.trim()
                          : 'Medical consultation & referral'
                    },
                  ],
                ),
                const SizedBox(height: 12),

                // Section 3: Selected Doctor
                if (_selectedDoctor != null)
                  _buildSummaryCard(
                    title: '3. RECEIVING DOCTOR',
                    icon: Icons.medical_services_rounded,
                    color: const Color(0xFF012A58),
                    isDark: isDark,
                    items: [
                      {
                        'label': 'Doctor Name',
                        'value': _selectedDoctor!.name.startsWith('Dr.')
                            ? _selectedDoctor!.name
                            : 'Dr. ${_selectedDoctor!.name}'
                      },
                      {
                        'label': 'Specialty',
                        'value': _selectedDoctor!.specialty
                      },
                      if (_selectedDoctor!.phone.isNotEmpty)
                        {
                          'label': 'Contact Number',
                          'value': _selectedDoctor!.phone.startsWith('+91')
                              ? _selectedDoctor!.phone
                              : '+91 ${_selectedDoctor!.phone}'
                        },
                      {
                        'label': 'Clinic',
                        'value': _selectedDoctor!.clinicName.isNotEmpty
                            ? _selectedDoctor!.clinicName
                            : 'GS HEALTH Partner Clinic'
                      },
                      {
                        'label': 'City & Pincode',
                        'value':
                            '${_selectedDoctor!.city.isNotEmpty ? _selectedDoctor!.city : "City"} • ${_selectedDoctor!.pincode}'
                      },
                    ],
                  ),
              ],
            ),
          ),
        ),

        // Bottom Action Bar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                OutlinedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () => setState(() => _currentStep = 2),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                  ),
                  child: Text(_tr('back_btn', 'Back')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _isSubmitting ? null : _submitReferral,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF012A58),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _isSubmitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.5, color: Colors.white),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.check_circle_outline_rounded,
                                    size: 18, color: Colors.white),
                                const SizedBox(width: 8),
                                Text(_tr('submit_referral', 'Submit Referral'),
                                    style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white)),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────
  // STEP 3: CONFIRM REFERRAL (DENTIST MODE)
  // ─────────────────────────────────────────────
  Widget _buildDentistStep3ConfirmReferral(bool isDark, Color primaryColor) {
    final currentDoc = _patientService.currentDoctor;
    final docName = (currentDoc != null && currentDoc.name.isNotEmpty)
        ? (currentDoc.name.startsWith('Dr.')
            ? currentDoc.name
            : 'Dr. ${currentDoc.name}')
        : 'Attending Doctor';
    final clinicName = (currentDoc != null && currentDoc.clinicName.isNotEmpty)
        ? currentDoc.clinicName
        : 'Registered Clinic';
    final docSpecialty = (currentDoc != null && currentDoc.specialty.isNotEmpty)
        ? currentDoc.specialty
        : 'Medical Practitioner';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Referral Details & Confirmation',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Review patient clinical information before dispatching referral.',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        if (_submissionErrorMessage != null)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFE3434).withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: const Color(0xFFFE3434).withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline_rounded,
                    color: Color(0xFFFE3434), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _submissionErrorMessage!,
                    style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFFFE3434),
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),

        // Summary Cards & Editable Clinical Notes
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Section 1: Referring Doctor (You)
                _buildSummaryCard(
                  title: '1. REFERRING DOCTOR (You)',
                  icon: Icons.person_pin_rounded,
                  color: const Color(0xFFFE3434),
                  isDark: isDark,
                  items: [
                    {'label': 'Doctor Name', 'value': docName},
                    {'label': 'Specialty', 'value': docSpecialty},
                    {'label': 'Clinic', 'value': clinicName},
                    if (currentDoc != null && currentDoc.phone.isNotEmpty)
                      {
                        'label': 'Contact Phone',
                        'value': currentDoc.phone.startsWith('+91')
                            ? currentDoc.phone
                            : '+91 ${currentDoc.phone}'
                      },
                  ],
                ),
                const SizedBox(height: 12),

                // Section 2: Referred Patient
                _buildSummaryCard(
                  title: '2. REFERRED PATIENT',
                  icon: Icons.person_add_rounded,
                  color: const Color(0xFFFE3434),
                  isDark: isDark,
                  items: [
                    {
                      'label': 'Patient Name',
                      'value': _nameController.text.trim()
                    },
                    {
                      'label': 'Mobile Number',
                      'value': '+91 ${_mobileController.text.trim()}'
                    },
                    {
                      'label': 'Age & Gender',
                      'value': '${_ageController.text.trim()} Years • $_gender'
                    },
                    {'label': 'City', 'value': _cityController.text.trim()},
                  ],
                ),
                const SizedBox(height: 12),

                // Section 3: Clinical Diagnosis / Notes
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.assignment_rounded,
                              size: 18, color: Color(0xFF012A58)),
                          SizedBox(width: 8),
                          Text(
                            '3. CLINICAL REFERRAL NOTES',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                              color: Color(0xFF012A58),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Divider(height: 1, thickness: 1),
                      const SizedBox(height: 10),
                      _buildFieldLabel('Required Specialist / Category', isDark,
                          isRequired: true),
                      DropdownButtonFormField<String>(
                        key: ValueKey('refer_specialist_dropdown_$_requiredSpecialist'),
                        initialValue: _specialtyOptions.contains(_requiredSpecialist) ? _requiredSpecialist : null,
                        hint: Text(
                          (_selectedDoctor != null && _selectedDoctor!.specialty.trim().isEmpty)
                              ? 'Specialization not available'
                              : (_requiredSpecialist.trim().isNotEmpty
                                  ? _requiredSpecialist.trim()
                                  : 'Select specialization'),
                          style: TextStyle(
                            color: isDark ? Colors.white60 : const Color(0xFF64748B),
                            fontSize: 13,
                          ),
                        ),
                        dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                        decoration: _inputDecoration('Select category', isDark),
                        items: _specialtyOptions
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (val) => setState(() => _requiredSpecialist = val ?? ''),
                      ),
                      const SizedBox(height: 12),
                      _buildFieldLabel(
                          'Clinical Complaint / Reason for Referral', isDark,
                          isRequired: true),
                      TextFormField(
                        controller: _complaintController,
                        style: TextStyle(
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500),
                        cursorColor: primaryColor,
                        maxLines: 3,
                        decoration: _inputDecoration(
                            'Describe clinical findings, symptoms, x-ray notes, treatment required...',
                            isDark),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Section 4: Receiving Doctor
                if (_selectedDoctor != null)
                  _buildSummaryCard(
                    title: '4. RECEIVING SPECIALIST',
                    icon: Icons.medical_services_rounded,
                    color: const Color(0xFF012A58),
                    isDark: isDark,
                    items: [
                      {
                        'label': 'Doctor Name',
                        'value': _selectedDoctor!.name.startsWith('Dr.')
                            ? _selectedDoctor!.name
                            : 'Dr. ${_selectedDoctor!.name}'
                      },
                      {
                        'label': 'Specialty',
                        'value': _selectedDoctor!.specialty
                      },
                      if (_selectedDoctor!.phone.isNotEmpty)
                        {
                          'label': 'Contact Number',
                          'value': _selectedDoctor!.phone.startsWith('+91')
                              ? _selectedDoctor!.phone
                              : '+91 ${_selectedDoctor!.phone}'
                        },
                      {
                        'label': 'Clinic',
                        'value': _selectedDoctor!.clinicName.isNotEmpty
                            ? _selectedDoctor!.clinicName
                            : 'GS HEALTH Partner Clinic'
                      },
                      {
                        'label': 'City & Pincode',
                        'value':
                            '${_selectedDoctor!.city.isNotEmpty ? _selectedDoctor!.city : "City"} • ${_selectedDoctor!.pincode}'
                      },
                    ],
                  ),
              ],
            ),
          ),
        ),

        // Bottom Action Bar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            border: Border(
                top: BorderSide(
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0))),
          ),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                OutlinedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () => setState(() => _currentStep = 2),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                  ),
                  child: Text(_tr('back_btn', 'Back')),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _isSubmitting ? null : _submitReferral,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF012A58),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: _isSubmitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.5, color: Colors.white),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.check_circle_outline_rounded,
                                    size: 18, color: Colors.white),
                                const SizedBox(width: 8),
                                Text(_tr('send_referral', 'Send Referral'),
                                    style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.white)),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard({
    required String title,
    required IconData icon,
    required Color color,
    required bool isDark,
    required List<Map<String, String>> items,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, thickness: 1),
          const SizedBox(height: 10),
          ...items.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 120,
                      child: Text(
                        item['label'] ?? '',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        item['value'] ?? '',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
              )),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────
  // STEP 4: REFERRAL SUBMITTED (SUCCESS SCREEN)
  // ─────────────────────────────────────────────
  Widget _buildStep4Success(bool isDark, Color primaryColor) {
    final doctorName = _createdReferral?.doctorName ??
        (_selectedDoctor != null
            ? (_selectedDoctor!.name.startsWith('Dr.')
                ? _selectedDoctor!.name
                : 'Dr. ${_selectedDoctor!.name}')
            : 'Doctor');
    final patientName =
        _createdReferral?.referredPatientName ?? _nameController.text.trim();
    final patientMobile = _createdReferral?.referredPatientMobile ??
        _mobileController.text.trim();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        children: [
          const SizedBox(height: 8),

          // Success Circle Icon
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: const Color(0xFF012A58).withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: Icon(Icons.check_circle_rounded,
                  size: 48, color: Color(0xFF012A58)),
            ),
          ),
          const SizedBox(height: 14),

          Text(
            _tr('referral_sent_success', 'Referral Submitted Successfully!'),
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),

          Text(
            '$patientName has been referred to $doctorName.',
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),

          // Referral Details Summary Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFCBD5E1)),
            ),
            child: Column(
              children: [
                _buildSuccessRow('Referred Patient', patientName, isDark),
                if (_cityController.text.trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _buildSuccessRow('City', _cityController.text.trim(), isDark),
                ],
                const SizedBox(height: 8),
                _buildSuccessRow('Receiving Doctor', doctorName, isDark),
                const SizedBox(height: 8),
                _buildSuccessRow(
                    'Reason',
                    _complaintController.text.trim().isNotEmpty
                        ? _complaintController.text.trim()
                        : 'Medical consultation & referral',
                    isDark),
                const SizedBox(height: 8),
                _buildSuccessRow('Status', 'Pending Review', isDark,
                    isBadge: true, badgeColor: const Color(0xFFFE3434)),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // WhatsApp Action Status Banner (truthful — never claims "sent" before user sends inside WhatsApp)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF128C7E).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: const Color(0xFF128C7E).withValues(alpha: 0.30)),
            ),
            child: Row(
              children: [
                const Icon(Icons.chat_bubble_outline_rounded,
                    color: Color(0xFF128C7E), size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    AppointmentWhatsAppHelper.formatWhatsAppDigits(
                                patientMobile)
                            .isNotEmpty
                        ? 'Tap below to open WhatsApp and send the referral details to $patientName (+91 $patientMobile).'
                        : 'Referred patient mobile number is missing or invalid for WhatsApp.',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0F766E),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Open WhatsApp Button with Detailed Doctor Information
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton.icon(
              key: const Key('refer_dialog_send_whatsapp_btn'),
              icon:
                  const Icon(Icons.chat_rounded, size: 18, color: Colors.white),
              label: const Text(
                'Send Referral via WhatsApp',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF128C7E),
                disabledBackgroundColor: const Color(0xFFCBD5E1),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: AppointmentWhatsAppHelper.formatWhatsAppDigits(
                          patientMobile)
                      .isEmpty
                  ? null
                  : () async {
                      final ref = _createdReferral;
                      final doc = _selectedDoctor;

                      // Priority for doctor name:
                      // 1. Explicitly selected doctor in this session
                      // 2. Created referral doctorName (if not fallback)
                      String rawDocName = '';
                      if (doc != null &&
                          doc.name.trim().isNotEmpty &&
                          doc.name != 'Dr. Specialist' &&
                          doc.name != 'Doctor') {
                        rawDocName = doc.name.trim();
                      } else if (ref != null &&
                          ref.doctorName.trim().isNotEmpty &&
                          ref.doctorName != 'Dr. Specialist' &&
                          ref.doctorName != 'Doctor') {
                        rawDocName = ref.doctorName.trim();
                      } else if (doc != null && doc.name.trim().isNotEmpty) {
                        rawDocName = doc.name.trim();
                      } else {
                        rawDocName =
                            ref?.doctorName.trim() ?? 'Specialist Doctor';
                      }

                      // Clean duplicate "Dr. Dr" prefixes
                      while (rawDocName.toLowerCase().startsWith('dr. dr.') ||
                          rawDocName.toLowerCase().startsWith('dr. dr ') ||
                          rawDocName.toLowerCase().startsWith('dr dr ')) {
                        rawDocName = rawDocName.substring(3).trim();
                        if (rawDocName.startsWith('.')) {
                          rawDocName = rawDocName.substring(1).trim();
                        }
                      }
                      final docName =
                          (rawDocName.toLowerCase().startsWith('dr.') ||
                                  rawDocName.toLowerCase().startsWith('dr '))
                              ? rawDocName
                              : 'Dr. $rawDocName';

                final specialty = (doc?.specialty.trim().isNotEmpty == true)
                    ? doc!.specialty.trim()
                    : (ref?.displayDoctorSpecialty ?? 'Specialization not available');
                final qual = (doc?.qualification.isNotEmpty == true && doc!.qualification != 'BDS, MDS') ? ' (${doc.qualification})' : '';
                final clinic = (doc?.clinicName.isNotEmpty == true && doc!.clinicName != 'GS HEALTH Partner Clinic' && doc.clinicName != 'DentaGuru Partner Clinic')
                    ? doc.clinicName
                    : (ref?.doctorClinicName.isNotEmpty == true ? ref!.doctorClinicName : (doc?.clinicName ?? ''));

                      final locationParts = [
                        if (doc?.clinicAddress.isNotEmpty == true)
                          doc!.clinicAddress
                        else if (ref?.doctorLocation.isNotEmpty == true)
                          ref!.doctorLocation,
                        if (doc?.city.isNotEmpty == true)
                          doc!.city
                        else if (ref?.doctorCity.isNotEmpty == true)
                          ref!.doctorCity,
                        if (doc?.pincode.isNotEmpty == true)
                          'PIN: ${doc!.pincode}'
                        else if (ref?.doctorPincode.isNotEmpty == true)
                          'PIN: ${ref!.doctorPincode}',
                      ].where((s) => s.trim().isNotEmpty).toList();

                      final fullAddress = locationParts.join(', ');

                      // Build Google Maps query for pinpoint navigation
                      String mapUrl = '';
                      if (doc != null &&
                          doc.latitude != null &&
                          doc.longitude != null) {
                        mapUrl =
                            'https://maps.google.com/?q=${doc.latitude},${doc.longitude}';
                      } else {
                        final mapQueryParts = [
                          if (clinic.isNotEmpty &&
                              clinic != 'GS HEALTH Partner Clinic' &&
                              clinic != 'DentaGuru Partner Clinic')
                            clinic,
                          if (doc?.clinicAddress.isNotEmpty == true)
                            doc!.clinicAddress
                          else if (ref?.doctorLocation.isNotEmpty == true)
                            ref!.doctorLocation,
                          if (doc?.city.isNotEmpty == true)
                            doc!.city
                          else if (ref?.doctorCity.isNotEmpty == true)
                            ref!.doctorCity,
                          if (doc?.pincode.isNotEmpty == true)
                            doc!.pincode
                          else if (ref?.doctorPincode.isNotEmpty == true)
                            ref!.doctorPincode,
                        ].where((s) => s.trim().isNotEmpty).toList();

                        final mapQuery = mapQueryParts.join(', ');
                        if (mapQuery.isNotEmpty) {
                          mapUrl =
                              'https://maps.google.com/?q=${Uri.encodeComponent(mapQuery)}';
                        }
                      }

                      final docPhone = (doc?.phone.isNotEmpty == true)
                          ? doc!.phone
                          : (ref?.doctorPhone ?? '');
                      final referringDoc = _patientService.currentDoctor;
                      final referringDocName =
                          (referringDoc != null && referringDoc.name.isNotEmpty)
                              ? (referringDoc.name.startsWith('Dr.')
                                  ? referringDoc.name
                                  : 'Dr. ${referringDoc.name}')
                              : null;

                      final buffer = StringBuffer();
                      buffer.writeln('Hi $patientName,');
                      buffer.writeln();
                      if (widget.isDentistMode && referringDocName != null) {
                        buffer.writeln(
                            'This is $referringDocName from GS HEALTH. I have referred you to *$docName*$qual for specialized medical care.');
                      } else {
                        buffer.writeln(
                            'I have referred you to *$docName*$qual on GS HEALTH for your healthcare consultation.');
                      }
                      buffer.writeln();
                      buffer.writeln('👨‍⚕️ *Doctor & Clinic Details:*');
                      buffer.writeln('• *Doctor:* $docName');
                      buffer.writeln('• *Specialty:* $specialty');
                      if (clinic.isNotEmpty) {
                        buffer.writeln('• *Clinic:* $clinic');
                      }
                      if (docPhone.isNotEmpty) {
                        buffer.writeln('• *Doctor Mobile:* +91 $docPhone');
                      }
                      if (fullAddress.isNotEmpty) {
                        buffer.writeln('• *Address:* $fullAddress');
                      }
                      if (mapUrl.isNotEmpty) {
                        buffer.writeln('• 📍 *Location Map:* $mapUrl');
                      }
                      if (doc != null && doc.experienceYears > 0) {
                        buffer.writeln(
                            '• *Experience:* ${doc.experienceYears}+ Years (${doc.rating} ⭐)');
                      }
                      if (_complaintController.text.trim().isNotEmpty) {
                        buffer.writeln();
                        buffer.writeln(
                            '📋 *Clinical Reason / Diagnosis:* ${_complaintController.text.trim()}');
                      }
                      buffer.writeln();
                      buffer.writeln(
                          'You can reach out directly to the clinic or doctor to schedule your appointment. Wishing you the best of health!');

                      final messenger = ScaffoldMessenger.of(context);
                      final launched =
                          await AppointmentWhatsAppHelper.launchDirectWhatsApp(
                        patientPhone: patientMobile,
                        message: buffer.toString(),
                      );
                      if (!launched && mounted) {
                        messenger.showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Could not open WhatsApp. Ensure WhatsApp is installed and try again.'),
                            backgroundColor: Color(0xFFB91C1C),
                          ),
                        );
                      }
                    },
            ),
          ),
          const SizedBox(height: 10),

          // Buttons
          SizedBox(
            width: double.infinity,
            height: 46,
            child: ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                if (widget.onViewMyReferrals != null) {
                  widget.onViewMyReferrals!();
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: primaryColor,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(_tr('my_referrals', 'View My Referrals'),
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 40,
            child: TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                _tr('back_to_dashboard', 'Back to Dashboard'),
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white70 : Colors.black54),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildSuccessRow(String label, String value, bool isDark,
      {bool isBadge = false, Color badgeColor = const Color(0xFF012A58)}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: TextStyle(
                fontSize: 12, color: isDark ? Colors.white54 : Colors.black54),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        if (isBadge)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              value,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor),
            ),
          )
        else
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : const Color(0xFF0F172A)),
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}
