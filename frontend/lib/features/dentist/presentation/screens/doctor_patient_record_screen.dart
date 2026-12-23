import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/models/prescription_template_model.dart';
import '../../../../core/widgets/single_line_phone_text.dart';

/// GS HEALTH – Patient Record Screen (Doctor view)
/// Vertically scrollable single page combining header, patient details, 4 stats,
/// Write Rx & Refer actions, and 3 tabs (Tooth chart & notes, Visits, Treatments).
class DoctorPatientRecordScreen extends StatefulWidget {
  final PatientProfile patient;
  final VoidCallback? onWriteRx;
  final VoidCallback? onRefer;
  final int? visitsCountOverride;
  final int? completedCountOverride;
  final int? treatmentsCountOverride;
  final int? consultsCountOverride;
  final Set<int>? plannedTeethOverride;
  final bool showToothChart;

  const DoctorPatientRecordScreen({
    super.key,
    required this.patient,
    this.onWriteRx,
    this.onRefer,
    this.visitsCountOverride,
    this.completedCountOverride,
    this.treatmentsCountOverride,
    this.consultsCountOverride,
    this.plannedTeethOverride,
    this.showToothChart = false,
  });

  @override
  State<DoctorPatientRecordScreen> createState() => _DoctorPatientRecordScreenState();
}

class _DoctorPatientRecordScreenState extends State<DoctorPatientRecordScreen> {
  final PatientProblemService _patientService = PatientProblemService();
  int _selectedTabIndex = 0; // 0: Tooth chart & notes, 1: Visits, 2: Treatments
  late Set<int> _plannedTeeth;
  List<String>? _liveLanguages;
  PatientProfile? _livePatient;

  @override
  void initState() {
    super.initState();
    _plannedTeeth = widget.plannedTeethOverride != null
        ? Set<int>.from(widget.plannedTeethOverride!)
        : <int>{};
    _patientService.addListener(_onServiceUpdated);
    unawaited(_refreshLatestPatientDetails());
  }

  @override
  void dispose() {
    _patientService.removeListener(_onServiceUpdated);
    super.dispose();
  }

  void _onServiceUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshLatestPatientDetails() async {
    final pid = widget.patient.id.trim();
    if (pid.isEmpty ||
        pid.startsWith('pat_') ||
        pid.startsWith('assoc_') ||
        SessionService().currentSession == null) {
      return;
    }
    try {
      final res = await ApiService().fetchDoctorPatientById(pid);
      if (res['success'] == true && res['patient'] is Map) {
        final pMap = Map<String, dynamic>.from(res['patient'] as Map);
        final freshLangs = PatientProfile.parseLanguages(
          pMap['languages'],
          preferredFallback: pMap['preferredLanguage'] ?? pMap['preferred_language'],
        );
        _patientService.upsertPatientLanguagesInCache(
          patientId: pid,
          phone: (pMap['phone'] ?? widget.patient.phone).toString(),
          languages: freshLangs,
        );
        final refreshed = PatientProfile(
          id: (pMap['id'] ?? pid).toString().trim(),
          name: (pMap['name'] ?? widget.patient.name).toString().trim(),
          email: (pMap['email'] ?? widget.patient.email).toString().trim(),
          phone: (pMap['phone'] ?? widget.patient.phone).toString().trim(),
          age: (pMap['age'] ?? widget.patient.age).toString().trim(),
          gender: (pMap['gender'] ?? widget.patient.gender).toString().trim(),
          bloodGroup: (pMap['bloodGroup'] ?? pMap['blood_group'] ?? widget.patient.bloodGroup).toString().trim(),
          emergencyContact: (pMap['emergencyContact'] ?? pMap['emergency_contact'] ?? widget.patient.emergencyContact).toString().trim(),
          address: (pMap['address'] ?? widget.patient.address).toString().trim(),
          city: (pMap['city'] ?? widget.patient.city).toString().trim(),
          state: (pMap['state'] ?? widget.patient.state).toString().trim(),
          district: (pMap['district'] ?? widget.patient.district)?.toString().trim(),
          pincode: (pMap['pincode'] ?? widget.patient.pincode).toString().trim(),
          languages: freshLangs,
          photoBytes: widget.patient.photoBytes,
          profileImageUrl: (pMap['profileImageUrl'] ?? pMap['profile_image_url'] ?? widget.patient.profileImageUrl)?.toString(),
        );
        if (mounted) {
          setState(() {
            _liveLanguages = freshLangs;
            _livePatient = refreshed;
          });
        }
      }
      final fetchedRecords = await ApiService().fetchMedicalRecords(
        patientId: pid,
        doctorId: _patientService.currentDoctor?.id,
      );
      for (final rec in fetchedRecords) {
        if (rec is Map) {
          _patientService.addMedicalRecord(Map<String, dynamic>.from(rec));
        }
      }
    } catch (_) {}
  }

  PatientProfile _resolveEffectivePatient() {
    if (_livePatient != null) return _livePatient!;
    final pid = widget.patient.id.trim();
    final pDigits = widget.patient.phone.replaceAll(RegExp(r'\D'), '');
    final p10 = pDigits.length >= 10 ? pDigits.substring(pDigits.length - 10) : pDigits;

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

    return matchIn(_patientService.doctorOwnedPatients) ??
        matchIn(_patientService.allPatients) ??
        widget.patient;
  }

  String _formatPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) {
      return '+91 $digits';
    } else if (digits.length > 10 && digits.startsWith('91')) {
      return '+91 ${digits.substring(2)}';
    } else if (raw.isNotEmpty) {
      return raw.startsWith('+') ? raw : '+$raw';
    }
    return 'Not provided';
  }

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static final RegExp _internalCodePattern = RegExp(
    r'^(pat_|ref_pat_|assoc_|req_|rec-|rx-|doc_|clinic_|appt_)',
    caseSensitive: false,
  );

  String _cleanReadableValue(String? raw, {String fallback = ''}) {
    final val = (raw ?? '').trim();
    if (val.isEmpty) return fallback;
    final lower = val.toLowerCase();
    if (lower == 'null' || lower == 'undefined' || lower == 'n/a' || lower == 'none') {
      return fallback;
    }
    if (_uuidPattern.hasMatch(val) || _internalCodePattern.hasMatch(val)) {
      return fallback;
    }
    return val;
  }

  String _humanizeStatus(String raw) {
    final upper = raw.trim().toUpperCase().replaceAll(' ', '_');
    switch (upper) {
      case 'PENDING':
      case 'PENDING_REVIEW':
      case 'AWAITING_CONFIRMATION':
        return 'Pending';
      case 'CONFIRMED':
      case 'ACCEPTED':
        return 'Confirmed';
      case 'IN_PROGRESS':
        return 'In Progress';
      case 'DELAYED':
        return 'Delayed';
      case 'PATIENT_DELAY_PENDING':
        return 'Awaiting Response';
      case 'RESCHEDULED':
        return 'Rescheduled';
      case 'COMPLETED':
        return 'Completed';
      case 'CANCELLED':
      case 'CANCELED':
        return 'Cancelled';
      case 'REJECTED':
        return 'Declined';
      case 'NO_SHOW':
        return 'No Show';
      default:
        if (upper.isEmpty) return 'Scheduled';
        return upper
            .split('_')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0]}${w.substring(1).toLowerCase()}')
            .join(' ');
    }
  }

  Color _statusAccentColor(String raw) {
    final upper = raw.trim().toUpperCase();
    if (upper == 'COMPLETED') return const Color(0xFF047857);
    if (upper == 'CONFIRMED' || upper == 'ACCEPTED') return const Color(0xFF012A58);
    if (upper == 'IN_PROGRESS' || upper == 'DELAYED') return const Color(0xFFB45309);
    if (upper == 'CANCELLED' || upper == 'CANCELED' || upper == 'REJECTED' || upper == 'NO_SHOW') {
      return const Color(0xFFDC2626);
    }
    return const Color(0xFF475569);
  }

  String _humanizeRecordCategory(String raw) {
    final clean = _cleanReadableValue(raw);
    if (clean.isEmpty) return 'Medical Record';
    final lower = clean.toLowerCase().replaceAll('-', '_');
    switch (lower) {
      case 'prescription':
      case 'e_prescription':
      case 'doctor_issued':
        return 'Prescription';
      case 'xray':
      case 'x_ray':
      case 'dental x-ray':
        return 'X-Ray';
      case 'lab_report':
      case 'lab report':
        return 'Lab Report';
      case 'document':
      case 'patient_upload':
        return 'Medical Document';
      case 'chart':
      case 'dental_chart':
        return 'Clinical Chart';
      default:
        if (clean.contains('_')) {
          return clean
              .split('_')
              .where((w) => w.isNotEmpty)
              .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
              .join(' ');
        }
        return '${clean[0].toUpperCase()}${clean.substring(1)}';
    }
  }

  String _formatReadableDate(String raw, {DateTime? fallbackDate}) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final trimmed = raw.trim();
    DateTime? parsed = trimmed.isNotEmpty ? DateTime.tryParse(trimmed) : null;
    if (parsed == null && trimmed.contains('/')) {
      final parts = trimmed.split('/');
      if (parts.length == 3) {
        final d = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final y = int.tryParse(parts[2]);
        if (d != null && m != null && y != null && m >= 1 && m <= 12) {
          parsed = DateTime(y, m, d);
        }
      }
    }
    parsed ??= fallbackDate;
    if (parsed == null) return _cleanReadableValue(trimmed, fallback: 'Date unavailable');
    final local = parsed.toLocal();
    return '${local.day} ${months[(local.month - 1).clamp(0, 11)]} ${local.year}';
  }

  String _getInitials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return 'P';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  List<PatientConsultationRequest> _getPatientRequests() {
    final cleanPhone = widget.patient.phone.replaceAll(RegExp(r'\D'), '');
    final raw10 = cleanPhone.length >= 10 ? cleanPhone.substring(cleanPhone.length - 10) : cleanPhone;
    final nameLower = widget.patient.name.trim().toLowerCase();
    final pId = widget.patient.id.trim();

    return _patientService.requests.where((r) {
      if (pId.isNotEmpty && r.patientId == pId) return true;
      if (nameLower.isNotEmpty && r.patientName.trim().toLowerCase() == nameLower) return true;
      final rPhone = r.patientPhone.replaceAll(RegExp(r'\D'), '');
      if (raw10.isNotEmpty && rPhone.contains(raw10)) return true;
      return false;
    }).toList();
  }

  List<Map<String, dynamic>> _getPatientRecords() {
    final nameLower = widget.patient.name.trim().toLowerCase();
    final pId = widget.patient.id.trim();

    return _patientService.medicalRecords.where((rec) {
      final recPid = (rec['patientId'] ?? rec['patient_id'] ?? '').toString().trim();
      final recName = (rec['patientName'] ?? '').toString().trim().toLowerCase();
      if (pId.isNotEmpty && recPid == pId) return true;
      if (nameLower.isNotEmpty && recName == nameLower) return true;
      return false;
    }).toList();
  }

  void _handleWriteRx(BuildContext context) {
    if (widget.onWriteRx != null) {
      widget.onWriteRx!();
      return;
    }
    _showInternalPrescriptionModal(context);
  }

  void _handleRefer(BuildContext context) {
    if (widget.onRefer != null) {
      widget.onRefer!();
      return;
    }
    PatientProblemService().setPendingReferralPatient(widget.patient);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    } else {
      context.go('/dentist');
    }
  }

  void _showInternalPrescriptionModal(BuildContext context) {
    final pName = widget.patient.name.isNotEmpty ? widget.patient.name : 'Patient';
    final diagnosisController = TextEditingController();
    final medController = TextEditingController();
    final dosageController = TextEditingController();
    final frequencyController = TextEditingController();
    final durationController = TextEditingController();
    final notesController = TextEditingController();

    String selectedMedicationName = '';
    String selectedDiagnosisPreset = '';

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFF012A58).withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.receipt_long_rounded, color: Color(0xFF012A58), size: 24),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Issue E-Prescription',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: Color(0xFF0F172A)),
                                ),
                                Text(
                                  'Patient: $pName',
                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                      const Divider(height: 24, color: Color(0xFFE2E8F0)),
                      const Text('Diagnosis / Clinical Condition',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: Color(0xFF0F172A))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        key: const Key('rx_modal_diagnosis_dropdown'),
                        isExpanded: true,
                        initialValue: dentalDiagnosisPresets.contains(selectedDiagnosisPreset)
                            ? selectedDiagnosisPreset
                            : 'Dental Evaluation',
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                        items: dentalDiagnosisPresets.map((d) {
                          return DropdownMenuItem(
                            value: d,
                            child: Text(d, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setModalState(() {
                              selectedDiagnosisPreset = val;
                              diagnosisController.text = val;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 14),
                      const Text('Prescribed Medication',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: Color(0xFF0F172A))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        key: const Key('rx_modal_medication_dropdown'),
                        isExpanded: true,
                        initialValue: dentalPrescriptionTemplates.any((t) => t.name == selectedMedicationName)
                            ? selectedMedicationName
                            : 'Amoxicillin 500mg',
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        ),
                        items: dentalPrescriptionTemplates.map((template) {
                          return DropdownMenuItem(
                            value: template.name,
                            child: Text('${template.name} (${template.category})',
                                style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null) {
                            final matched = dentalPrescriptionTemplates.firstWhere(
                              (t) => t.name == val,
                              orElse: () => dentalPrescriptionTemplates.first,
                            );
                            setModalState(() {
                              selectedMedicationName = val;
                              medController.text = matched.name;
                              dosageController.text = matched.defaultDosage;
                              frequencyController.text = matched.defaultFrequency;
                              durationController.text = matched.defaultDuration;
                              notesController.text = matched.defaultInstructions;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Dosage',
                                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Color(0xFF0F172A))),
                                const SizedBox(height: 4),
                                TextField(
                                  controller: dosageController,
                                  decoration: InputDecoration(
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  ),
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Duration',
                                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Color(0xFF0F172A))),
                                const SizedBox(height: 4),
                                TextField(
                                  controller: durationController,
                                  decoration: InputDecoration(
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                  ),
                                  style: const TextStyle(fontSize: 12.5),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Text('Frequency',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Color(0xFF0F172A))),
                      const SizedBox(height: 4),
                      TextField(
                        controller: frequencyController,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 14),
                      const Text('Instructions / Notes for Patient',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12, color: Color(0xFF0F172A))),
                      const SizedBox(height: 4),
                      TextField(
                        controller: notesController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      const SizedBox(height: 20),
                      ElevatedButton.icon(
                        key: const Key('rx_modal_submit_button'),
                        icon: const Icon(Icons.check_circle_rounded, size: 18),
                        label: const Text('Send Digital E-Prescription to Patient',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF012A58),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        onPressed: () async {
                          final diagnosis = diagnosisController.text.trim();
                          final medName = medController.text.trim();
                          final dosage = dosageController.text.trim();
                          final freq = frequencyController.text.trim();
                          final duration = durationController.text.trim();
                          final notes = notesController.text.trim();

                          final newRecord = {
                            'id': 'REC-${DateTime.now().millisecondsSinceEpoch}',
                            'patient_id': widget.patient.id.isNotEmpty ? widget.patient.id : pName,
                            'patientName': pName,
                            'type': 'prescription',
                            'title': diagnosis.isNotEmpty ? diagnosis : 'Digital Prescription Slips',
                            'diagnosis': diagnosis.isNotEmpty ? diagnosis : 'Medical Care',
                            'subtitle': 'Diagnosis: ${diagnosis.isNotEmpty ? diagnosis : "Medical Care"} (${medName.isNotEmpty ? medName : "Medication"})',
                            'doctorId': _patientService.currentDoctor?.id ?? '',
                            'doctorName': _patientService.currentDoctor?.name ?? 'Attending Doctor',
                            'clinicName': _patientService.currentDoctor?.clinicName ?? 'GS HEALTH Clinic',
                            'date': DateTime.now().toString().split(' ').first,
                            'instructions': notes,
                            'items': [
                              {
                                'name': medName.isNotEmpty ? medName : 'Amoxicillin 500mg',
                                'dosage': dosage.isNotEmpty ? dosage : '1 Capsule',
                                'frequency': freq.isNotEmpty ? freq : 'Twice Daily',
                                'duration': duration.isNotEmpty ? duration : '7 Days',
                                'instructions': notes,
                                'status': 'Active',
                              }
                            ],
                          };

                          final apiRes = await ApiService().createMedicalRecord(
                            patientId: widget.patient.id.isNotEmpty ? widget.patient.id : pName,
                            patientName: pName,
                            dentistId: _patientService.currentDoctor?.id,
                            specialty: _patientService.currentDoctor?.specialty,
                            diagnosis: diagnosis.isNotEmpty ? diagnosis : 'Medical Care',
                            instructions: notes,
                            type: 'prescription',
                            title: 'Digital Prescription Slips',
                            subtitle: 'Diagnosis: ${diagnosis.isNotEmpty ? diagnosis : "Medical Care"} (${medName.isNotEmpty ? medName : "Medication"})',
                            doctorName: _patientService.currentDoctor?.name ?? 'Attending Doctor',
                            clinicName: _patientService.currentDoctor?.clinicName ?? 'GS HEALTH Clinic',
                            items: [
                              {
                                'name': medName.isNotEmpty ? medName : 'Amoxicillin 500mg',
                                'dosage': dosage.isNotEmpty ? dosage : '1 Capsule',
                                'frequency': freq.isNotEmpty ? freq : 'Twice Daily',
                                'duration': duration.isNotEmpty ? duration : '7 Days',
                                'instructions': notes,
                                'status': 'Active',
                              }
                            ],
                          );

                          if (apiRes['success'] != true) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(apiRes['message']?.toString() ?? 'Failed to issue prescription. Please try again.'),
                                  backgroundColor: Colors.red.shade700,
                                  duration: const Duration(seconds: 3),
                                ),
                              );
                            }
                            return;
                          }

                          final persistedRecord = apiRes['record'] is Map
                              ? <String, dynamic>{...newRecord, ...Map<String, dynamic>.from(apiRes['record'] as Map)}
                              : newRecord;
                          _patientService.addMedicalRecord(persistedRecord);

                          _patientService.addNotification(
                            recipientRole: 'Patient',
                            recipientId: widget.patient.id.isNotEmpty ? widget.patient.id : pName,
                            title: '💊 New E-Prescription Issued!',
                            message: 'Dr. ${_patientService.currentDoctor?.name ?? "Attending Doctor"} has issued an E-Prescription for $diagnosis.',
                          );

                          if (context.mounted) {
                            Navigator.of(dialogCtx).pop();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('💊 Digital E-Prescription issued to $pName! Live in Patient Health Locker.'),
                                backgroundColor: const Color(0xFF012A58),
                                duration: const Duration(seconds: 3),
                              ),
                            );
                            setState(() {});
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final patientRequests = _getPatientRequests();
    final patientRecords = _getPatientRecords();

    final totalAppointmentsCount = patientRequests.length;
    final completedCount = widget.completedCountOverride ??
        patientRequests
            .where((r) => r.status.trim().toUpperCase() == 'COMPLETED')
            .length;
    final visitsCount = widget.visitsCountOverride ?? completedCount;
    final treatmentsCount = widget.treatmentsCountOverride ?? patientRecords.length;
    final consultsCount = widget.consultsCountOverride ??
        (patientRequests.where((r) => r.problemCategory.toLowerCase().contains('consult')).isNotEmpty
            ? patientRequests.where((r) => r.problemCategory.toLowerCase().contains('consult')).length
            : (patientRequests.isNotEmpty ? patientRequests.length : 0));

    final effectivePatient = _resolveEffectivePatient();
    final resolvedLangList = _liveLanguages ??
        (effectivePatient.hasPreferredLanguage
            ? effectivePatient.cleanLanguages
            : widget.patient.cleanLanguages);
    final hasPreferredLanguages = resolvedLangList.isNotEmpty;
    final languagesStr = hasPreferredLanguages
        ? resolvedLangList.join(', ')
        : PatientProfile.languageNotProvidedLabel;
    final cityStr = _cleanReadableValue(
      effectivePatient.city.trim().isNotEmpty ? effectivePatient.city : widget.patient.city,
    );
    final stateStr = _cleanReadableValue(
      effectivePatient.state.trim().isNotEmpty ? effectivePatient.state : widget.patient.state,
    );
    final districtStr = _cleanReadableValue(
      effectivePatient.district?.trim().isNotEmpty == true ? effectivePatient.district : widget.patient.district,
    );
    final pincodeStr = _cleanReadableValue(
      effectivePatient.pincode.trim().isNotEmpty ? effectivePatient.pincode : widget.patient.pincode,
    );
    final addressStr = _cleanReadableValue(
      effectivePatient.address.trim().isNotEmpty ? effectivePatient.address : widget.patient.address,
    );
    final emailStr = _cleanReadableValue(
      effectivePatient.email.trim().isNotEmpty ? effectivePatient.email : widget.patient.email,
    );
    final ageRaw = _cleanReadableValue(
      effectivePatient.age.trim().isNotEmpty ? effectivePatient.age : widget.patient.age,
    );
    final ageStr = ageRaw.isNotEmpty
        ? (ageRaw.toLowerCase().contains('year') || ageRaw.toLowerCase().contains('yr')
            ? ageRaw
            : '$ageRaw yrs')
        : '';
    final genderStr = _cleanReadableValue(
      effectivePatient.gender.trim().isNotEmpty ? effectivePatient.gender : widget.patient.gender,
    );
    final bloodGroupStr = _cleanReadableValue(
      effectivePatient.bloodGroup.trim().isNotEmpty ? effectivePatient.bloodGroup : widget.patient.bloodGroup,
    );
    final emergencyRaw = _cleanReadableValue(
      effectivePatient.emergencyContact.trim().isNotEmpty
          ? effectivePatient.emergencyContact
          : widget.patient.emergencyContact,
    );
    final isLikelyPhone = RegExp(r'^[+\d\s\-()]{7,18}$').hasMatch(emergencyRaw);
    final emergencyStr = isLikelyPhone ? emergencyRaw : '';
    final phoneStr = _formatPhone(
      effectivePatient.phone.trim().isNotEmpty ? effectivePatient.phone : widget.patient.phone,
    );
    final displayPatientName = _cleanReadableValue(
      widget.patient.name.trim().isNotEmpty ? widget.patient.name : effectivePatient.name,
      fallback: 'Patient',
    );
    final profileSummaryParts = <String>[
      if (ageStr.isNotEmpty) ageStr,
      if (genderStr.isNotEmpty) genderStr,
      if (bloodGroupStr.isNotEmpty) 'Blood $bloodGroupStr',
    ];

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('doctor_patient_record_scroll_view'),
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Header (Back button + Patient record + Patient Name) ──
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      InkWell(
                        key: const Key('patient_record_back_button'),
                        onTap: () => Navigator.of(context).pop(),
                        borderRadius: BorderRadius.circular(22),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: const Color(0xFFE2E8F0)),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.chevron_left_rounded,
                              size: 26,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Patient record',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF64748B),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              displayPatientName,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                                letterSpacing: -0.4,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // ── Section 1: Patient Profile Card ──
                  Container(
                    key: const Key('patient_profile_card'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 60,
                              height: 60,
                              decoration: BoxDecoration(
                                color: const Color(0xFF0F172A),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: widget.patient.photoBytes != null && widget.patient.photoBytes!.isNotEmpty
                                  ? Image.memory(widget.patient.photoBytes!, fit: BoxFit.cover)
                                  : Center(
                                      child: Text(
                                        _getInitials(displayPatientName),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 20,
                                        ),
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'PATIENT PROFILE',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.7,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    displayPatientName,
                                    style: const TextStyle(
                                      fontSize: 18.5,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF0F172A),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  if (profileSummaryParts.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      profileSummaryParts.join(' · '),
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF475569),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),

                        // 4 Stat Cards in a row (Responsive width, numbers & labels never truncated)
                        Row(
                          children: [
                            _buildStatCard(
                              keyName: 'stat_visits',
                              value: '$visitsCount',
                              label: 'Visits',
                            ),
                            const SizedBox(width: 8),
                            _buildStatCard(
                              keyName: 'stat_completed',
                              value: '$completedCount',
                              label: 'Completed',
                            ),
                            const SizedBox(width: 8),
                            _buildStatCard(
                              keyName: 'stat_treatments',
                              value: '$treatmentsCount',
                              label: 'Treatments',
                            ),
                            const SizedBox(width: 8),
                            _buildStatCard(
                              keyName: 'stat_consults',
                              value: '$consultsCount',
                              label: 'Consults',
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Two Action Buttons side by side
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton.icon(
                                key: const Key('patient_record_write_rx_button'),
                                onPressed: () => _handleWriteRx(context),
                                icon: const Icon(Icons.edit_note_rounded, size: 18),
                                label: const Text(
                                  'Write Rx',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF012A58),
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  elevation: 0,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ElevatedButton.icon(
                                key: const Key('patient_record_refer_button'),
                                onPressed: () => _handleRefer(context),
                                icon: const Icon(Icons.share_outlined, size: 16, color: Color(0xFF0F172A)),
                                label: const Text(
                                  'Refer',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: Color(0xFF0F172A),
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFF1F5F9),
                                  foregroundColor: const Color(0xFF0F172A),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  elevation: 0,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // ── Sections 2–4: Personal, Contact & Medical Information (Responsive Grid) ──
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final isWide = constraints.maxWidth >= 680;
                      final personalCard = _buildInfoSectionCard(
                        keyName: 'patient_personal_info_card',
                        title: 'Personal Information',
                        icon: Icons.person_outline_rounded,
                        children: [
                          _buildInfoRow(
                            icon: Icons.cake_outlined,
                            label: 'Age',
                            value: ageStr.isNotEmpty ? ageStr : 'Not provided',
                            isMuted: ageStr.isEmpty,
                          ),
                          _buildInfoRow(
                            icon: Icons.wc_rounded,
                            label: 'Gender',
                            value: genderStr.isNotEmpty ? genderStr : 'Not provided',
                            isMuted: genderStr.isEmpty,
                          ),
                          if (districtStr.isNotEmpty)
                            _buildInfoRow(
                              icon: Icons.map_outlined,
                              label: 'District',
                              value: districtStr,
                            ),
                          Row(
                            key: const Key('patient_record_preferred_language_row'),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(Icons.translate_rounded, size: 15, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Preferred Language',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      languagesStr,
                                      key: const Key('patient_record_preferred_language_value'),
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: hasPreferredLanguages
                                            ? const Color(0xFF0F172A)
                                            : const Color(0xFF94A3B8),
                                        fontWeight: hasPreferredLanguages
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      );

                      final contactCard = _buildInfoSectionCard(
                        keyName: 'patient_contact_info_card',
                        title: 'Contact Information',
                        icon: Icons.contact_phone_outlined,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 2),
                                child: Icon(Icons.phone_outlined, size: 15, color: Color(0xFF64748B)),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Mobile Number',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF64748B),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    SingleLinePhoneText(
                                      phoneStr,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        color: Color(0xFF0F172A),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          _buildInfoRow(
                            icon: Icons.email_outlined,
                            label: 'Email',
                            value: emailStr.isNotEmpty ? emailStr : 'Not provided',
                            isMuted: emailStr.isEmpty,
                          ),
                          if (cityStr.isNotEmpty)
                            _buildInfoRow(
                              icon: Icons.location_city_outlined,
                              label: 'City',
                              value: cityStr,
                            ),
                          if (stateStr.isNotEmpty || pincodeStr.isNotEmpty)
                            _buildInfoRow(
                              icon: Icons.location_on_outlined,
                              label: stateStr.isNotEmpty && pincodeStr.isNotEmpty
                                  ? 'State & Pincode'
                                  : (stateStr.isNotEmpty ? 'State' : 'Pincode'),
                              value: [
                                if (stateStr.isNotEmpty) stateStr,
                                if (pincodeStr.isNotEmpty) pincodeStr,
                              ].join(' - '),
                            ),
                          if (addressStr.isNotEmpty)
                            _buildInfoRow(
                              icon: Icons.home_outlined,
                              label: 'Address',
                              value: addressStr,
                              maxLines: 3,
                            ),
                        ],
                      );

                      final medicalCard = _buildInfoSectionCard(
                        keyName: 'patient_medical_info_card',
                        title: 'Medical Information',
                        icon: Icons.medical_information_outlined,
                        children: [
                          _buildInfoRow(
                            icon: Icons.bloodtype_outlined,
                            label: 'Blood Group',
                            value: bloodGroupStr.isNotEmpty ? bloodGroupStr : 'Not provided',
                            isMuted: bloodGroupStr.isEmpty,
                          ),
                          _buildInfoRow(
                            icon: Icons.emergency_outlined,
                            label: 'Emergency Contact',
                            value: emergencyStr.isNotEmpty ? emergencyStr : 'Not provided',
                            isMuted: emergencyStr.isEmpty,
                          ),
                        ],
                      );

                      if (isWide) {
                        return Column(
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: personalCard),
                                const SizedBox(width: 12),
                                Expanded(child: contactCard),
                              ],
                            ),
                            const SizedBox(height: 12),
                            medicalCard,
                          ],
                        );
                      }
                      return Column(
                        children: [
                          personalCard,
                          const SizedBox(height: 12),
                          contactCard,
                          const SizedBox(height: 12),
                          medicalCard,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 18),

                  // ── Horizontal Tabs (Visits, Treatments, and optional Tooth chart & notes) ──
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: [
                        if (widget.showToothChart) ...[
                          _buildTabPill(
                            keyName: 'tab_tooth_chart',
                            index: 0,
                            title: 'Tooth chart & notes',
                          ),
                          const SizedBox(width: 8),
                        ],
                        _buildTabPill(
                          keyName: 'tab_visits',
                          index: widget.showToothChart ? 1 : 0,
                          title: 'Visits ($totalAppointmentsCount)',
                        ),
                        const SizedBox(width: 8),
                        _buildTabPill(
                          keyName: 'tab_treatments',
                          index: widget.showToothChart ? 2 : 1,
                          title: 'Treatments ($treatmentsCount)',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // ── Tab Content ──
                  if (widget.showToothChart && _selectedTabIndex == 0) ...[
                    _buildToothChartTab(),
                  ] else if (_selectedTabIndex == (widget.showToothChart ? 1 : 0)) ...[
                    _buildVisitsTab(patientRequests),
                  ] else ...[
                    _buildTreatmentsTab(patientRecords),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInfoSectionCard({
    required String keyName,
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    final spacedChildren = <Widget>[];
    for (int i = 0; i < children.length; i++) {
      if (i > 0) spacedChildren.add(const SizedBox(height: 12));
      spacedChildren.add(children[i]);
    }
    return Container(
      key: Key(keyName),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: const Color(0xFF012A58).withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 17, color: const Color(0xFF012A58)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 12),
          ...spacedChildren,
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required IconData icon,
    required String label,
    required String value,
    bool isMuted = false,
    int maxLines = 2,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 15, color: const Color(0xFF64748B)),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF64748B),
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                style: TextStyle(
                  fontSize: 13.5,
                  color: isMuted ? const Color(0xFF94A3B8) : const Color(0xFF0F172A),
                  fontWeight: isMuted ? FontWeight.w500 : FontWeight.w600,
                ),
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatCard({
    required String keyName,
    required String value,
    required String label,
  }) {
    return Expanded(
      child: Container(
        key: Key(keyName),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: Color(0xFF64748B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabPill({
    required String keyName,
    required int index,
    required String title,
  }) {
    final isSelected = _selectedTabIndex == index;
    return InkWell(
      key: Key(keyName),
      onTap: () => setState(() => _selectedTabIndex = index),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF012A58) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? const Color(0xFF012A58) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Text(
          title,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF0F172A),
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  // ── Tab 0: Tooth Chart & Notes (Screenshot 2 & 3) ──
  Widget _buildToothChartTab() {
    return Column(
      key: const Key('tooth_chart_tab_content'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Note: As strictly instructed, do NOT display "Add treatment note" button!
        // Tooth Chart 4 Quadrants Container
        Container(
          key: const Key('tooth_chart_container'),
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildQuadrantSection('Upper right', [18, 17, 16, 15, 14, 13, 12, 11]),
              const SizedBox(height: 14),
              _buildQuadrantSection('Upper left', [21, 22, 23, 24, 25, 26, 27, 28]),
              const SizedBox(height: 14),
              _buildQuadrantSection('Lower left', [31, 32, 33, 34, 35, 36, 37, 38]),
              const SizedBox(height: 14),
              _buildQuadrantSection('Lower right', [48, 47, 46, 45, 44, 43, 42, 41]),
              const SizedBox(height: 16),
              // Status Legend (Planned indicator)
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFE3434),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'Planned',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Empty state: No treatment notes yet
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.medical_services_outlined,
                  color: Color(0xFF64748B),
                  size: 28,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'No treatment notes yet',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Add a note after each visit to build the tooth chart.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuadrantSection(String title, List<int> teeth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: Color(0xFF64748B),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: teeth.map((tooth) {
            final isPlanned = _plannedTeeth.contains(tooth);
            return Expanded(
              child: GestureDetector(
                onTap: () {
                  setState(() {
                    if (isPlanned) {
                      _plannedTeeth.remove(tooth);
                    } else {
                      _plannedTeeth.add(tooth);
                    }
                  });
                },
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  height: 44,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isPlanned ? const Color(0xFFFE3434) : const Color(0xFFE2E8F0),
                      width: isPlanned ? 1.5 : 1,
                    ),
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$tooth',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: isPlanned ? const Color(0xFFFE3434) : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  // ── Tab 1: Visits Tab ──
  Widget _buildVisitsTab(List<PatientConsultationRequest> requests) {
    if (requests.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.calendar_today_outlined,
                color: Color(0xFF64748B),
                size: 26,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'No visits recorded yet',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Appointments and consultation visits will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      key: const Key('patient_visits_list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10, left: 2),
          child: Text(
            'Appointment History',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
        ...requests.map((req) {
          final dateStr = _formatReadableDate(
            req.confirmedDate ?? '',
            fallbackDate: req.submittedAt,
          );
          final timeStr = _cleanReadableValue(req.confirmedTimeSlot);
          final modeStr = req.displayConsultationMode.trim();
          final statusLabel = _humanizeStatus(req.status);
          final statusColor = _statusAccentColor(req.status);
          final doctorName = _cleanReadableValue(
            req.assignedDoctorName?.trim().isNotEmpty == true
                ? req.assignedDoctorName
                : req.displayDoctorName,
          );
          final clinicName = _cleanReadableValue(
            req.assignedDoctorClinic?.trim().isNotEmpty == true
                ? req.assignedDoctorClinic
                : req.preferredDoctorClinic,
          );
          final categoryText = _cleanReadableValue(
            req.problemCategory,
            fallback: 'Medical Consultation',
          );
          final descriptionText = _cleanReadableValue(req.problemDescription);

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF012A58).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.event_available_rounded,
                              color: Color(0xFF012A58),
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  timeStr.isNotEmpty ? '$dateStr · $timeStr' : dateStr,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF0F172A),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (modeStr.isNotEmpty)
                                  Text(
                                    modeStr,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF64748B),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        statusLabel,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  categoryText,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0F172A),
                  ),
                ),
                if (doctorName.isNotEmpty || clinicName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (doctorName.isNotEmpty) doctorName,
                      if (clinicName.isNotEmpty) clinicName,
                    ].join(' · '),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFF475569),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (descriptionText.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    descriptionText,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }

  // ── Tab 2: Treatments Tab ──
  Widget _buildTreatmentsTab(List<Map<String, dynamic>> records) {
    if (records.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.folder_open_outlined,
                color: Color(0xFF64748B),
                size: 26,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'No treatments recorded yet',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Treatment procedures, prescriptions, and health reports will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      key: const Key('patient_treatments_list'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 10, left: 2),
          child: Text(
            'Medical Records',
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
        ),
        ...records.map((rec) {
          final title = _cleanReadableValue(
            rec['title']?.toString(),
            fallback: 'Medical Record',
          );
          final category = _humanizeRecordCategory(
            (rec['category'] ?? rec['type'] ?? '').toString(),
          );
          final rawDate = (rec['date'] ?? rec['uploadedAt'] ?? '').toString();
          final date = rawDate.trim().isNotEmpty ? _formatReadableDate(rawDate) : '';
          final doctorName = _cleanReadableValue(
            (rec['doctorName'] ?? rec['doctor_name'] ?? '').toString(),
          );
          final description = _cleanReadableValue(
            (rec['subtitle'] ?? rec['instructions'] ?? rec['description'] ?? '').toString(),
          );

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF012A58).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        category,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF012A58),
                        ),
                      ),
                    ),
                  ],
                ),
                if (date.isNotEmpty || doctorName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (date.isNotEmpty) date,
                      if (doctorName.isNotEmpty) doctorName,
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    description,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF334155)),
                  ),
                ],
              ],
            ),
          );
        }),
      ],
    );
  }
}
