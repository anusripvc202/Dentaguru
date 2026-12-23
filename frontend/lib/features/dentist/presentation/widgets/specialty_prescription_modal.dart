import 'package:flutter/material.dart';
import '../../../../core/models/specialty_clinical_config.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/prescription_pdf_generator.dart';
import 'rx_patient_selector_sheet.dart';

/// Dynamic multi-specialty E-Prescription creation modal.
/// Adapts clinical fields to the doctor's registered specialization across ALL medical departments.
/// Strictly manual doctor entry & approval — never auto-generates medicines with AI.
class SpecialtyPrescriptionModal extends StatefulWidget {
  final String patientId;
  final String patientName;
  final String patientPhone;
  final String doctorId;
  final String doctorName;
  final String doctorSpecialty;
  final String doctorQualification;
  final String clinicName;
  final String? appointmentId;
  final String? initialDiagnosis;
  final String? initialSymptoms;
  final bool allowSwitchPatient;
  final Future<PatientProfile?> Function(
      BuildContext context, String currentPatientId)? onSwitchPatient;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
      createRecordOverride;
  final void Function(Map<String, dynamic> savedRecord)? onIssued;

  const SpecialtyPrescriptionModal({
    super.key,
    required this.patientId,
    required this.patientName,
    this.patientPhone = '',
    required this.doctorId,
    required this.doctorName,
    required this.doctorSpecialty,
    this.doctorQualification = '',
    this.clinicName = 'GS HEALTH Clinic',
    this.appointmentId,
    this.initialDiagnosis,
    this.initialSymptoms,
    this.allowSwitchPatient = false,
    this.onSwitchPatient,
    this.createRecordOverride,
    this.onIssued,
  });

  static Future<Map<String, dynamic>?> show(
    BuildContext context, {
    required String patientId,
    required String patientName,
    String patientPhone = '',
    required String doctorId,
    required String doctorName,
    required String doctorSpecialty,
    String doctorQualification = '',
    String clinicName = 'GS HEALTH Clinic',
    String? appointmentId,
    String? initialDiagnosis,
    String? initialSymptoms,
    bool allowSwitchPatient = false,
    Future<PatientProfile?> Function(
        BuildContext context, String currentPatientId)? onSwitchPatient,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload)?
        createRecordOverride,
    void Function(Map<String, dynamic> savedRecord)? onIssued,
  }) {
    return showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SpecialtyPrescriptionModal(
        patientId: patientId,
        patientName: patientName,
        patientPhone: patientPhone,
        doctorId: doctorId,
        doctorName: doctorName,
        doctorSpecialty: doctorSpecialty,
        doctorQualification: doctorQualification,
        clinicName: clinicName,
        appointmentId: appointmentId,
        initialDiagnosis: initialDiagnosis,
        initialSymptoms: initialSymptoms,
        allowSwitchPatient: allowSwitchPatient,
        onSwitchPatient: onSwitchPatient,
        createRecordOverride: createRecordOverride,
        onIssued: onIssued,
      ),
    );
  }

  @override
  State<SpecialtyPrescriptionModal> createState() => _SpecialtyPrescriptionModalState();
}

class _SpecialtyPrescriptionModalState extends State<SpecialtyPrescriptionModal> {
  final PatientProblemService _problemService = PatientProblemService();
  late final SpecialtyClinicalProfile _profile;

  late final TextEditingController _diagnosisController;
  final Map<String, TextEditingController> _sectionControllers = {};
  final TextEditingController _followUpController = TextEditingController();
  final TextEditingController _generalAdviceController = TextEditingController();

  // Current medication draft inputs (doctor enters manually)
  final TextEditingController _medNameController = TextEditingController();
  final TextEditingController _dosageController = TextEditingController();
  final TextEditingController _frequencyController = TextEditingController();
  final TextEditingController _durationController = TextEditingController();
  final TextEditingController _medInstructionsController = TextEditingController();

  late String _activePatientId;
  late String _activePatientName;
  late String _activePatientPhone;
  String? _activeAppointmentId;

  final List<Map<String, dynamic>> _medications = [];
  int? _editingIndex;
  bool _doctorApproved = true;
  bool _isSaving = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _activePatientId = widget.patientId.trim();
    _activePatientName = widget.patientName.trim();
    _activePatientPhone = widget.patientPhone.trim();
    _activeAppointmentId = widget.appointmentId;
    _profile = SpecialtyClinicalConfig.forSpecialty(widget.doctorSpecialty);
    _diagnosisController = TextEditingController(text: (widget.initialDiagnosis ?? '').trim());

    for (final sec in _profile.prescriptionSchema.sections) {
      final initialText = (sec.key == 'symptoms' && (widget.initialSymptoms ?? '').trim().isNotEmpty)
          ? widget.initialSymptoms!.trim()
          : '';
      _sectionControllers[sec.key] = TextEditingController(text: initialText);
    }
  }

  bool _hasUnsavedChanges() {
    if (_diagnosisController.text.trim().isNotEmpty) return true;
    if (_sectionControllers.values.any((c) => c.text.trim().isNotEmpty)) return true;
    if (_followUpController.text.trim().isNotEmpty) return true;
    if (_generalAdviceController.text.trim().isNotEmpty) return true;
    if (_medications.isNotEmpty) return true;
    if (_medNameController.text.trim().isNotEmpty) return true;
    if (_dosageController.text.trim().isNotEmpty) return true;
    if (_frequencyController.text.trim().isNotEmpty) return true;
    if (_durationController.text.trim().isNotEmpty) return true;
    if (_medInstructionsController.text.trim().isNotEmpty) return true;
    return false;
  }

  void _resetFormForPatient(PatientProfile nextPatient) {
    _diagnosisController.clear();
    for (final c in _sectionControllers.values) {
      c.clear();
    }
    _followUpController.clear();
    _generalAdviceController.clear();
    _medNameController.clear();
    _dosageController.clear();
    _frequencyController.clear();
    _durationController.clear();
    _medInstructionsController.clear();

    setState(() {
      _activePatientId = nextPatient.id.trim();
      _activePatientName = nextPatient.name.trim();
      _activePatientPhone = nextPatient.phone.trim();
      _activeAppointmentId = null;
      _medications.clear();
      _editingIndex = null;
      _doctorApproved = true;
      _validationError = null;
    });
  }

  Future<void> _handleChangePatient() async {
    if (_isSaving) return;
    final currentName = _activePatientName.isNotEmpty ? _activePatientName : 'the current patient';

    final picked = await (widget.onSwitchPatient != null
        ? widget.onSwitchPatient!(context, _activePatientId)
        : RxPatientSelectorSheet.show(
            context,
            selectedPatientId: _activePatientId,
          ));

    if (!mounted || picked == null) return;
    if (picked.id.trim() == _activePatientId) return;

    if (_hasUnsavedChanges()) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          key: const Key('rx_switch_patient_confirm_dialog'),
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Text(
            'Switch Patient?',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          content: Text(
            'Unsaved prescription details for $currentName will be cleared when switching to ${picked.name.trim().isNotEmpty ? picked.name.trim() : "the selected patient"}.',
            style: const TextStyle(
              fontSize: 13.5,
              color: Color(0xFF475569),
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              key: const Key('rx_switch_patient_cancel_btn'),
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF64748B),
                ),
              ),
            ),
            ElevatedButton(
              key: const Key('rx_switch_patient_confirm_btn'),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text(
                'Switch & Clear',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }

    _resetFormForPatient(picked);
  }

  String _shortActivePatientId() {
    final id = _activePatientId.trim();
    if (id.isEmpty || PatientProblemService.isSyntheticPatientId(id)) return '';
    if (id.length > 10) return id.substring(0, 8).toUpperCase();
    return id.toUpperCase();
  }

  @override
  void dispose() {
    _diagnosisController.dispose();
    for (final c in _sectionControllers.values) {
      c.dispose();
    }
    _followUpController.dispose();
    _generalAdviceController.dispose();
    _medNameController.dispose();
    _dosageController.dispose();
    _frequencyController.dispose();
    _durationController.dispose();
    _medInstructionsController.dispose();
    super.dispose();
  }

  void _addOrUpdateMedicationItem() {
    final name = _medNameController.text.trim();
    if (name.isEmpty) {
      setState(() => _validationError = 'Enter a medication name before adding it to the prescription.');
      return;
    }
    final item = <String, dynamic>{
      'name': name,
      'dosage': _dosageController.text.trim(),
      'frequency': _frequencyController.text.trim(),
      'duration': _durationController.text.trim(),
      'instructions': _medInstructionsController.text.trim(),
      'status': 'Active',
    };
    setState(() {
      _validationError = null;
      if (_editingIndex != null && _editingIndex! >= 0 && _editingIndex! < _medications.length) {
        _medications[_editingIndex!] = item;
        _editingIndex = null;
      } else {
        _medications.add(item);
      }
      _medNameController.clear();
      _dosageController.clear();
      _frequencyController.clear();
      _durationController.clear();
      _medInstructionsController.clear();
    });
  }

  void _startEditingItem(int index) {
    final item = _medications[index];
    setState(() {
      _editingIndex = index;
      _medNameController.text = (item['name'] ?? '').toString();
      _dosageController.text = (item['dosage'] ?? '').toString();
      _frequencyController.text = (item['frequency'] ?? '').toString();
      _durationController.text = (item['duration'] ?? '').toString();
      _medInstructionsController.text = (item['instructions'] ?? '').toString();
    });
  }

  void _removeItem(int index) {
    setState(() {
      _medications.removeAt(index);
      if (_editingIndex == index) {
        _editingIndex = null;
        _medNameController.clear();
        _dosageController.clear();
        _frequencyController.clear();
        _durationController.clear();
        _medInstructionsController.clear();
      } else if (_editingIndex != null && _editingIndex! > index) {
        _editingIndex = _editingIndex! - 1;
      }
    });
  }

  Future<void> _pickFollowUpDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      final formatted =
          '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      setState(() {
        _followUpController.text = formatted;
      });
    }
  }

  Map<String, dynamic> _buildDraftRecordPayload(List<Map<String, dynamic>> effectiveItems) {
    final diagnosis = _diagnosisController.text.trim();
    final sections = <String, dynamic>{};
    for (final sec in _profile.prescriptionSchema.sections) {
      final val = _sectionControllers[sec.key]?.text.trim() ?? '';
      if (val.isNotEmpty) {
        sections[sec.key] = val;
      }
    }
    final primaryMedLabel = effectiveItems.isNotEmpty
        ? effectiveItems.map((m) => (m['name'] ?? '').toString()).where((s) => s.isNotEmpty).take(2).join(', ')
        : 'Clinical Care Plan';
    final todayIso = DateTime.now().toIso8601String();

    return {
      'id': 'RX-${DateTime.now().millisecondsSinceEpoch}',
      'patient_id': _activePatientId,
      'patientId': _activePatientId,
      'patientName': _activePatientName,
      'dentistId': widget.doctorId,
      'doctorId': widget.doctorId,
      'appointmentId': _activeAppointmentId ?? '',
      'recordSource': 'doctor_issued',
      'type': 'prescription',
      'category': 'Prescription',
      'specialty': _profile.name,
      'department': _profile.name,
      'title': diagnosis.isNotEmpty ? diagnosis : '${_profile.name} E-Prescription',
      'diagnosis': diagnosis.isNotEmpty ? diagnosis : '${_profile.name} Consultation',
      'symptoms': (sections['symptoms'] ?? (_activePatientId == widget.patientId.trim() ? (widget.initialSymptoms ?? '') : '')).toString(),
      'subtitle': '${_profile.name} · ${diagnosis.isNotEmpty ? diagnosis : "Clinical Assessment"} ($primaryMedLabel)',
      'doctorName': widget.doctorName,
      'doctorQualification': widget.doctorQualification,
      'clinicName': widget.clinicName,
      'clinicalSections': sections,
      'followUpDate': _followUpController.text.trim(),
      'instructions': _generalAdviceController.text.trim(),
      'advice': _generalAdviceController.text.trim(),
      'approvedByDoctor': _doctorApproved,
      'date': todayIso.split('T').first,
      'issuedAt': todayIso,
      'items': effectiveItems,
    };
  }

  Future<void> _submitPrescription() async {
    if (_isSaving) return;

    if (_activePatientId.isEmpty ||
        PatientProblemService.isSyntheticPatientId(_activePatientId)) {
      setState(() => _validationError =
          'Please select a registered patient account before issuing an E-Prescription.');
      return;
    }

    final diagnosis = _diagnosisController.text.trim();
    if (diagnosis.isEmpty) {
      setState(() => _validationError = 'Please enter ${_profile.prescriptionSchema.diagnosisLabel}.');
      return;
    }
    if (!_doctorApproved) {
      setState(() => _validationError = 'Doctor review & approval confirmation is required before issuing.');
      return;
    }

    // Include any unsaved medication currently typed into the draft input
    final effectiveItems = List<Map<String, dynamic>>.from(_medications);
    if (_medNameController.text.trim().isNotEmpty) {
      final draft = <String, dynamic>{
        'name': _medNameController.text.trim(),
        'dosage': _dosageController.text.trim(),
        'frequency': _frequencyController.text.trim(),
        'duration': _durationController.text.trim(),
        'instructions': _medInstructionsController.text.trim(),
        'status': 'Active',
      };
      if (_editingIndex != null && _editingIndex! >= 0 && _editingIndex! < effectiveItems.length) {
        effectiveItems[_editingIndex!] = draft;
      } else {
        effectiveItems.add(draft);
      }
    }

    if (effectiveItems.isEmpty && _sectionControllers.values.every((c) => c.text.trim().isEmpty)) {
      setState(() => _validationError = 'Please add at least one medication or specialty clinical instruction.');
      return;
    }

    setState(() {
      _isSaving = true;
      _validationError = null;
    });

    final record = _buildDraftRecordPayload(effectiveItems);
    final payload = <String, dynamic>{
      'patientId': _activePatientId,
      'patientName': _activePatientName,
      'dentistId': widget.doctorId,
      'appointmentId': _activeAppointmentId,
      'type': 'prescription',
      'title': record['title'].toString(),
      'subtitle': record['subtitle'].toString(),
      'doctorName': widget.doctorName,
      'doctorQualification': widget.doctorQualification,
      'clinicName': widget.clinicName,
      'specialty': _profile.name,
      'department': _profile.name,
      'diagnosis': record['diagnosis'].toString(),
      'symptoms': record['symptoms'].toString(),
      'clinicalSections': Map<String, dynamic>.from(record['clinicalSections'] as Map),
      'followUpDate': record['followUpDate'].toString(),
      'instructions': record['instructions'].toString(),
      'approvedByDoctor': true,
      'items': effectiveItems,
    };

    try {
      final apiRes = widget.createRecordOverride != null
          ? await widget.createRecordOverride!(payload)
          : await ApiService().createMedicalRecord(
              patientId: _activePatientId,
              patientName: _activePatientName,
              dentistId: widget.doctorId,
              appointmentId: _activeAppointmentId,
              type: 'prescription',
              title: record['title'].toString(),
              subtitle: record['subtitle'].toString(),
              doctorName: widget.doctorName,
              doctorQualification: widget.doctorQualification,
              clinicName: widget.clinicName,
              specialty: _profile.name,
              department: _profile.name,
              diagnosis: record['diagnosis'].toString(),
              symptoms: record['symptoms'].toString(),
              clinicalSections: Map<String, dynamic>.from(record['clinicalSections'] as Map),
              followUpDate: record['followUpDate'].toString(),
              instructions: record['instructions'].toString(),
              approvedByDoctor: true,
              items: effectiveItems,
            );

      if (apiRes['success'] != true) {
        if (mounted) {
          setState(() {
            _isSaving = false;
            _validationError = apiRes['message']?.toString() ?? 'Unable to issue prescription right now.';
          });
        }
        return;
      }

      final serverRecord = (apiRes['record'] is Map)
          ? Map<String, dynamic>.from(apiRes['record'] as Map)
          : const <String, dynamic>{};
      final savedRecord = <String, dynamic>{
        ...record,
        ...serverRecord,
        if ((serverRecord['patientId'] ?? '').toString().trim().isEmpty)
          'patientId': _activePatientId,
        if ((serverRecord['patient_id'] ?? '').toString().trim().isEmpty)
          'patient_id': _activePatientId,
        if ((serverRecord['patientName'] ?? '').toString().trim().isEmpty)
          'patientName': _activePatientName,
        if ((serverRecord['patient_name'] ?? '').toString().trim().isEmpty)
          'patient_name': _activePatientName,
        if ((serverRecord['doctorId'] ?? '').toString().trim().isEmpty &&
            (serverRecord['dentistId'] ?? '').toString().trim().isEmpty)
          'dentistId': widget.doctorId,
      };

      _problemService.addMedicalRecord(savedRecord);
      _problemService.addNotification(
        recipientRole: 'Patient',
        recipientId: _activePatientId,
        title: 'New ${_profile.name} E-Prescription Issued',
        message:
            '${widget.doctorName} (${_profile.name}) issued your E-Prescription for ${record['diagnosis']}. View or download PDF in Locker.',
      );

      widget.onIssued?.call(savedRecord);
      if (!mounted) return;
      Navigator.of(context).pop(savedRecord);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _validationError = 'Unable to issue prescription: $e';
        });
      }
    }
  }

  InputDecoration _fieldDecoration(String label, {String? hint, IconData? icon}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
      prefixIcon: icon != null ? Icon(icon, size: 18, color: AppTheme.gsNavy) : null,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final schema = _profile.prescriptionSchema;
    return SafeArea(
      child: Dialog(
        key: const Key('specialty_prescription_modal'),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 560),
          padding: const EdgeInsets.all(20),
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header with dynamic Specialty Badge
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.receipt_long_rounded, color: AppTheme.gsNavy, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Flexible(
                              child: Text(
                                'Issue E-Prescription',
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5, color: AppTheme.textDark),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              key: const Key('rx_specialty_badge'),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                              decoration: BoxDecoration(
                                color: AppTheme.gsNavy.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                _profile.name,
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Doctor: ${widget.doctorName}',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppTheme.textMuted),
                    onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Selected Patient Context Bar (supports safe switching when enabled)
              Container(
                key: const Key('rx_selected_patient_banner'),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_outline_rounded, size: 18, color: AppTheme.gsNavy),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _activePatientName.isNotEmpty ? _activePatientName : 'No patient selected',
                            key: const Key('rx_selected_patient_name'),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (_activePatientPhone.isNotEmpty || _shortActivePatientId().isNotEmpty)
                            Text(
                              [
                                if (_activePatientPhone.isNotEmpty) _activePatientPhone,
                                if (_shortActivePatientId().isNotEmpty) 'ID: ${_shortActivePatientId()}',
                              ].join(' · '),
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    if (widget.allowSwitchPatient || widget.onSwitchPatient != null)
                      TextButton.icon(
                        key: const Key('rx_change_patient_button'),
                        onPressed: _isSaving ? null : _handleChangePatient,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                        label: const Text(
                          'Change',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: const Size(0, 30),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // 1. Specialty-Specific Diagnosis Field
              TextField(
                key: const Key('rx_diagnosis_input'),
                controller: _diagnosisController,
                style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13.5, fontWeight: FontWeight.w600),
                decoration: _fieldDecoration(
                  schema.diagnosisLabel,
                  hint: schema.diagnosisPlaceholder,
                  icon: Icons.medical_information_outlined,
                ),
              ),
              const SizedBox(height: 12),

              // 2. Dynamic Specialty-Specific Clinical Sections
              for (final sec in schema.sections) ...[
                TextField(
                  key: Key('rx_section_${sec.key}'),
                  controller: _sectionControllers[sec.key],
                  maxLines: sec.multiline ? 2 : 1,
                  style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w500),
                  decoration: _fieldDecoration(
                    sec.label,
                    hint: sec.placeholder,
                  ),
                ),
                const SizedBox(height: 10),
              ],

              // 3. Manual Medication Entry (Add / Edit / Remove multiple prescription items)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.medication_rounded, size: 16, color: AppTheme.gsNavy),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _editingIndex != null
                                ? 'Edit Medication Item #${_editingIndex! + 1}'
                                : 'Medications (Doctor Manual Entry)',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_medications.isNotEmpty)
                          Text(
                            '${_medications.length} added',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Added Medication Items List with Edit & Remove
                    if (_medications.isNotEmpty) ...[
                      ..._medications.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final item = entry.value;
                        final summary = [
                          (item['dosage'] ?? '').toString(),
                          (item['frequency'] ?? '').toString(),
                          (item['duration'] ?? '').toString(),
                        ].where((s) => s.trim().isNotEmpty).join(' · ');
                        return Container(
                          key: Key('rx_med_item_$idx'),
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _editingIndex == idx ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${idx + 1}. ℞ ${item['name']}',
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (summary.isNotEmpty)
                                      Text(
                                        summary,
                                        style: const TextStyle(fontSize: 11, color: AppTheme.textMedium),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: Key('rx_edit_item_$idx'),
                                tooltip: 'Edit item',
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.edit_outlined, size: 16, color: AppTheme.gsNavy),
                                onPressed: () => _startEditingItem(idx),
                              ),
                              IconButton(
                                key: Key('rx_remove_item_$idx'),
                                tooltip: 'Remove item',
                                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.delete_outline_rounded, size: 16, color: AppTheme.gsRed),
                                onPressed: () => _removeItem(idx),
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 6),
                    ],

                    TextField(
                      key: const Key('rx_med_name_input'),
                      controller: _medNameController,
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w600),
                      decoration: _fieldDecoration('Medication Name & Strength', hint: 'Enter prescribed medicine manually...'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('rx_med_dosage_input'),
                            controller: _dosageController,
                            style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
                            decoration: _fieldDecoration('Dosage', hint: 'e.g. 1 Tablet'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const Key('rx_med_frequency_input'),
                            controller: _frequencyController,
                            style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
                            decoration: _fieldDecoration('Frequency', hint: 'e.g. 1-0-1'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('rx_med_duration_input'),
                            controller: _durationController,
                            style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
                            decoration: _fieldDecoration('Duration', hint: 'e.g. 5 Days'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            key: const Key('rx_med_instructions_input'),
                            controller: _medInstructionsController,
                            style: const TextStyle(color: Color(0xFF0F172A), fontSize: 12.5),
                            decoration: _fieldDecoration('Usage Note', hint: 'e.g. After food'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        key: const Key('rx_add_medication_btn'),
                        onPressed: _addOrUpdateMedicationItem,
                        icon: Icon(_editingIndex != null ? Icons.check_rounded : Icons.add_rounded, size: 16),
                        label: Text(
                          _editingIndex != null ? 'Update Item' : 'Add Medication',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.gsNavy,
                          side: const BorderSide(color: AppTheme.gsNavy),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 4. General Instructions & Follow-up Date
              TextField(
                key: const Key('rx_general_advice_input'),
                controller: _generalAdviceController,
                maxLines: 2,
                style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                decoration: _fieldDecoration(
                  'Additional Advice / Instructions',
                  hint: 'Dietary, lifestyle, or general care instructions...',
                ),
              ),
              const SizedBox(height: 10),

              if (schema.showFollowUpDate)
                TextField(
                  key: const Key('rx_followup_date_input'),
                  controller: _followUpController,
                  readOnly: false,
                  style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13),
                  decoration: _fieldDecoration(
                    'Follow-up Date',
                    hint: 'YYYY-MM-DD (optional)',
                    icon: Icons.event_repeat_rounded,
                  ).copyWith(
                    suffixIcon: IconButton(
                      tooltip: 'Pick Follow-up Date',
                      icon: const Icon(Icons.calendar_today_rounded, size: 16, color: AppTheme.gsNavy),
                      onPressed: _pickFollowUpDate,
                    ),
                  ),
                ),

              const SizedBox(height: 10),

              // Doctor Manual Approval Checkbox
              CheckboxListTile(
                key: const Key('rx_doctor_approval_checkbox'),
                value: _doctorApproved,
                activeColor: AppTheme.gsNavy,
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'I have clinically reviewed and manually approved this prescription.',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                ),
                onChanged: (v) => setState(() => _doctorApproved = v ?? false),
              ),

              if (_validationError != null) ...[
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.gsRed.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.gsRed.withValues(alpha: 0.3)),
                  ),
                  child: Text(
                    _validationError!,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsRed),
                  ),
                ),
              ],

              // Action Buttons: Responsive Preview PDF + Approve & Issue
              LayoutBuilder(
                builder: (context, constraints) {
                  final textScale = MediaQuery.textScalerOf(context).scale(12.5) / 12.5;
                  final effectiveScale = textScale > 1.0 ? textScale : 1.0;
                  final stackVertically = constraints.maxWidth < (330.0 * effectiveScale);

                  final pdfButton = OutlinedButton.icon(
                    key: const Key('rx_preview_pdf_btn'),
                    onPressed: _isSaving
                        ? null
                        : () {
                            final previewItems = List<Map<String, dynamic>>.from(_medications);
                            if (_medNameController.text.trim().isNotEmpty) {
                              previewItems.add({
                                'name': _medNameController.text.trim(),
                                'dosage': _dosageController.text.trim(),
                                'frequency': _frequencyController.text.trim(),
                                'duration': _durationController.text.trim(),
                                'instructions': _medInstructionsController.text.trim(),
                              });
                            }
                            PrescriptionPdfGenerator.showPreviewDialog(
                              context,
                              record: _buildDraftRecordPayload(previewItems),
                            );
                          },
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                    label: const Text(
                      'PDF',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                      softWrap: false,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      side: const BorderSide(color: AppTheme.gsNavy),
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  );

                  final approveButton = ElevatedButton.icon(
                    key: const Key('rx_submit_button'),
                    onPressed: _isSaving ? null : _submitPrescription,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_rounded, size: 18),
                    label: Text(
                      _isSaving ? 'Issuing...' : 'Approve & Issue E-Prescription',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                      softWrap: true,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  );

                  if (stackVertically) {
                    return Column(
                      key: const Key('rx_action_buttons_stacked'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        approveButton,
                        const SizedBox(height: 10),
                        pdfButton,
                      ],
                    );
                  }

                  return Row(
                    key: const Key('rx_action_buttons_row'),
                    children: [
                      pdfButton,
                      const SizedBox(width: 10),
                      Expanded(child: approveButton),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}
