import 'package:flutter/material.dart';
import '../../../../core/constants/booking_rules_config.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/doctor_availability.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/widgets/single_line_phone_text.dart';

enum AppointmentManagementMode {
  details,
  reschedule,
  cancel,
}

class AppointmentManagementDialog extends StatefulWidget {
  final PatientConsultationRequest appointment;
  final AppointmentManagementMode initialMode;
  final VoidCallback? onUpdated;

  const AppointmentManagementDialog({
    super.key,
    required this.appointment,
    this.initialMode = AppointmentManagementMode.details,
    this.onUpdated,
  });

  static Future<void> show(
    BuildContext context, {
    required PatientConsultationRequest appointment,
    AppointmentManagementMode initialMode = AppointmentManagementMode.details,
    VoidCallback? onUpdated,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AppointmentManagementDialog(
        appointment: appointment,
        initialMode: initialMode,
        onUpdated: onUpdated,
      ),
    );
  }

  @override
  State<AppointmentManagementDialog> createState() => _AppointmentManagementDialogState();
}

class _AppointmentManagementDialogState extends State<AppointmentManagementDialog> {
  final PatientProblemService _patientService = PatientProblemService();

  late AppointmentManagementMode _mode;
  DateTime _newDate = DateTime.now().add(const Duration(days: 1));
  String? _newTimeSlot;
  bool _isProcessing = false;
  String? _errorMessage;
  List<Map<String, dynamic>> _assignmentTimeline = const [];
  DoctorAvailabilityModel? _rescheduleAvailability;
  Set<String> _blockedDateStrings = const {};
  bool _isLoadingSlots = false;
  int _availabilityRequestSeq = 0;

  static const List<String> _timeSlots = [
    '09:30 AM',
    '10:30 AM',
    '11:30 AM',
    '02:00 PM',
    '03:00 PM',
    '04:00 PM',
    '05:00 PM',
    '06:00 PM',
    '07:00 PM',
  ];

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    if (widget.appointment.confirmedTimeSlot != null && widget.appointment.confirmedTimeSlot!.isNotEmpty) {
      _newTimeSlot = widget.appointment.confirmedTimeSlot;
    }
    if (widget.initialMode == AppointmentManagementMode.details) {
      _loadAssignmentHistoryIfAvailable();
    } else if (widget.initialMode == AppointmentManagementMode.reschedule) {
      _loadRescheduleAvailability();
    }
  }

  String _formatYmd(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

  Future<void> _loadRescheduleAvailability({bool loadBlockedDates = true}) async {
    final docId = (widget.appointment.assignedDoctorId ?? '').trim();
    if (docId.isEmpty) return;
    final reqSeq = ++_availabilityRequestSeq;
    final consultMode = BookingRulesConfig.normalizeConsultationMode(
      widget.appointment.consultationMode ?? widget.appointment.problemCategory,
    );
    if (mounted) {
      setState(() {
        _isLoadingSlots = true;
      });
    }
    try {
      final availFuture = _patientService.getDoctorAvailability(
        docId,
        _newDate,
        consultationType: consultMode,
      );
      final blockedFuture = loadBlockedDates
          ? _patientService.getBlockedDates(docId)
          : Future.value(const <DoctorAvailabilityModel>[]);
      final results = await Future.wait([availFuture, blockedFuture]);
      if (!mounted || reqSeq != _availabilityRequestSeq) return;
      final avail = results[0] as DoctorAvailabilityModel;
      final blockedList = results[1] as List<DoctorAvailabilityModel>;
      final nextBlocked = loadBlockedDates
          ? blockedList.map((b) => b.date.split('T').first.trim()).where((s) => s.isNotEmpty).toSet()
          : _blockedDateStrings;
      setState(() {
        _rescheduleAvailability = avail;
        _blockedDateStrings = nextBlocked;
        _isLoadingSlots = false;
        if (_newTimeSlot != null &&
            (avail.isBlocked ||
                !avail.availableSlots.any((s) => s.toLowerCase() == _newTimeSlot!.toLowerCase()))) {
          _newTimeSlot = null;
        }
      });
    } catch (_) {
      if (!mounted || reqSeq != _availabilityRequestSeq) return;
      setState(() {
        _isLoadingSlots = false;
      });
    }
  }

  Future<void> _loadAssignmentHistoryIfAvailable() async {
    final req = widget.appointment;
    final pId = (req.patientId ?? _patientService.currentPatient.id).trim();
    final uuidRe = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
    if (pId.isEmpty || !uuidRe.hasMatch(pId)) return;
    final rows = await _patientService.fetchPatientAssignmentTimeline(pId);
    if (!mounted || rows.isEmpty) return;
    final reqId = req.id.trim();
    final matched = uuidRe.hasMatch(reqId)
        ? rows.where((r) => (r['request_id'] ?? '').toString().trim() == reqId).toList()
        : rows;
    final effective = matched.isNotEmpty ? matched : rows;
    if (effective.length <= 1) return; // Show history section whenever there was a doctor change / timeline
    setState(() {
      _assignmentTimeline = effective;
    });
  }

  String _formatDate(String? raw) {
    return PatientLocaleService().formatDateString(raw);
  }

  bool _isSlotBooked(String slot) {
    final docId = widget.appointment.assignedDoctorId ?? '';
    final docName = widget.appointment.assignedDoctorName ?? '';
    final dateStr = _newDate.toIso8601String().split('T').first;
    final candidateStart = BookingRulesConfig.parseClockSlotMinutes(slot);
    final candidateMode = BookingRulesConfig.normalizeConsultationMode(
      widget.appointment.consultationMode ?? widget.appointment.problemCategory,
    );
    final candidateOccupied = (widget.appointment.durationMinutes ?? BookingRulesConfig.durationForMode(candidateMode)) +
        (widget.appointment.bufferMinutes ?? BookingRulesConfig.bufferForMode(candidateMode));

    for (final req in _patientService.requests) {
      if (req.id == widget.appointment.id) continue;
      final s = req.status.toUpperCase();
      if (s == 'CANCELLED' || s == 'REJECTED' || s == 'NO_SHOW' || s == 'COMPLETED') continue;
      final reqDocId = req.assignedDoctorId ?? '';
      final reqDate = req.confirmedDate?.split('T').first ?? '';
      final reqSlot = (req.confirmedTimeSlot ?? '').trim();

      if ((reqDocId == docId || req.assignedDoctorName == docName) && reqDate == dateStr) {
        if (reqSlot.toLowerCase() == slot.toLowerCase()) return true;
        final existingStart = BookingRulesConfig.parseClockSlotMinutes(reqSlot);
        if (candidateStart != null && existingStart != null) {
          final existingMode = BookingRulesConfig.normalizeConsultationMode(
            req.consultationMode ?? req.problemCategory,
          );
          final existingOccupied = (req.durationMinutes ?? BookingRulesConfig.durationForMode(existingMode)) +
              (req.bufferMinutes ?? BookingRulesConfig.bufferForMode(existingMode)) +
              req.delayMinutes;
          if (BookingRulesConfig.intervalsOverlap(
            candidateStart,
            candidateStart + candidateOccupied,
            existingStart,
            existingStart + existingOccupied,
          )) {
            return true;
          }
        }
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return PatientLocaleScope(
      child: Builder(
        builder: (context) {
          final l10n = context.pl10n;
          return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      _mode == AppointmentManagementMode.details
                          ? l10n.t('appointment_details')
                          : _mode == AppointmentManagementMode.reschedule
                              ? l10n.t('reschedule_visit')
                              : l10n.t('cancel_visit'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: AppTheme.textDark),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const Divider(height: 16, color: Color(0xFFF1F5F9)),

              if (_errorMessage != null) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0x14FE3434),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0x40FE3434)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, color: Color(0xFFFE3434), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(fontSize: 12, color: Color(0xFFFE3434)),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (_mode == AppointmentManagementMode.details)
                _buildDetailsContent()
              else if (_mode == AppointmentManagementMode.reschedule)
                _buildRescheduleContent()
              else
                _buildCancelContent(),
            ],
          ),
        ),
      ),
    );
        },
      ),
    );
  }

  // Details View
  Widget _buildDetailsContent() {
    final req = widget.appointment;
    final isUpcoming = req.status.toUpperCase() != 'COMPLETED' &&
        req.status.toUpperCase() != 'CANCELLED' &&
        req.status.toUpperCase() != 'REJECTED';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Doctor Card
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0x14012A58),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x40012A58)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.15),
                child: Text(
                  req.assignedDoctorName != null && req.assignedDoctorName!.isNotEmpty
                      ? req.assignedDoctorName!.replaceAll('Dr.', '').replaceAll('Dr. ', '').trim()[0].toUpperCase()
                      : 'D',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.displayDoctorName.isNotEmpty
                          ? req.displayDoctorName
                          : (req.assignedDoctorName?.trim().isNotEmpty == true
                              ? req.assignedDoctorName!.trim()
                              : 'Attending Specialist'),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF012A58)),
                    ),
                    Text(
                      req.displayDoctorClinic.isNotEmpty
                          ? req.displayDoctorClinic
                          : (req.assignedDoctorClinic?.trim().isNotEmpty == true
                              ? req.assignedDoctorClinic!.trim()
                              : 'GS HEALTH Clinic'),
                      style: const TextStyle(fontSize: 11.5, color: Color(0xFF012A58)),
                    ),
                  ],
                ),
              ),
              _buildStatusBadge(req.status),
            ],
          ),
        ),
        const SizedBox(height: 16),

        _buildDetailItem(Icons.calendar_today_rounded, PatientLocaleService().t('date'), _formatDate(req.confirmedDate)),
        const SizedBox(height: 10),
        if (req.displayClinicPhone.isNotEmpty) ...[
          _buildDetailItem(Icons.phone_in_talk_rounded, 'Clinic Contact', req.displayClinicPhone, isPhone: true),
          const SizedBox(height: 10),
        ],
        _buildDetailItem(
          Icons.access_time_rounded,
          PatientLocaleService().t('time_slot'),
          req.confirmedTimeSlot != null && req.confirmedTimeSlot!.trim().isNotEmpty
              ? PatientLocaleService().formatTimeSlot(req.confirmedTimeSlot!)
              : PatientLocaleService().t('status_pending'),
        ),
        const SizedBox(height: 10),
        _buildDetailItem(Icons.medical_services_rounded, PatientLocaleService().t('treatment_problem'), req.problemCategory),
        if (req.problemDescription.isNotEmpty && req.problemDescription != 'Scheduled dental consultation' && req.problemDescription != 'Scheduled medical consultation') ...[
          const SizedBox(height: 10),
          _buildDetailItem(Icons.notes_rounded, PatientLocaleService().t('symptoms_notes'), req.problemDescription),
        ],
        const SizedBox(height: 10),
        _buildDetailItem(
          req.displayConsultationMode == 'Online'
              ? Icons.videocam_outlined
              : Icons.local_hospital_outlined,
          PatientLocaleService().t('consultation_mode'),
          req.displayConsultationMode == 'Online'
              ? PatientLocaleService().t('online_consultation')
              : PatientLocaleService().t('in_person_consultation'),
        ),
        if (req.delayMinutes > 0 || (req.estimatedStartTime != null && req.estimatedStartTime!.isNotEmpty)) ...[
          const SizedBox(height: 14),
          Container(
            key: const Key('appointment_delay_notice_card'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFF59E0B)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.schedule_send_rounded, size: 18, color: Color(0xFFB45309)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        req.estimatedStartTime != null && req.estimatedStartTime!.isNotEmpty
                            ? 'Doctor running ~${req.delayMinutes}m late • Est. start: ${req.estimatedStartTime}'
                            : 'Doctor running ~${req.delayMinutes} mins late',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 12.5,
                          color: Color(0xFF92400E),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton(
                      key: const Key('delay_action_wait_btn'),
                      onPressed: _isProcessing ? null : () => _handleDelayChoice('WAIT'),
                      child: Text(
                        req.patientDelayChoice == 'WAIT' ? 'Waiting ✓' : 'Wait',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    OutlinedButton(
                      key: const Key('delay_action_request_reschedule_btn'),
                      onPressed: _isProcessing
                          ? null
                          : () {
                              setState(() {
                                _mode = AppointmentManagementMode.reschedule;
                                _errorMessage = null;
                              });
                              _loadRescheduleAvailability();
                              _handleDelayChoice('REQUEST_RESCHEDULE', popAfter: false);
                            },
                      child: Text(PatientLocaleService().t('request_reschedule'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                    OutlinedButton(
                      key: const Key('delay_action_switch_doctor_btn'),
                      onPressed: _isProcessing ? null : _handleSwitchDoctorSuggestions,
                      child: Text(PatientLocaleService().t('switch_doctor'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (_assignmentTimeline.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            key: const Key('patient_assignment_history_section'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.history_rounded, size: 15, color: AppTheme.gsNavy),
                    SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Doctor Assignment History',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ..._assignmentTimeline.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final item = entry.value;
                  final isLatest = idx == _assignmentTimeline.length - 1;
                  final docName = (item['doctor_name'] ?? item['dentist_name'] ?? 'Assigned Doctor').toString();
                  final prevDoc = (item['previous_doctor_name'] ?? item['previous_dentist_name'] ?? '').toString().trim();
                  final reason = (item['assignment_reason'] ?? item['reason'] ?? '').toString().trim();
                  return Padding(
                    padding: EdgeInsets.only(bottom: isLatest ? 0 : 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 4),
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isLatest ? const Color(0xFF16A34A) : const Color(0xFF94A3B8),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                prevDoc.isNotEmpty ? '$prevDoc → $docName' : docName,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isLatest ? FontWeight.w700 : FontWeight.w600,
                                  color: AppTheme.textDark,
                                ),
                              ),
                              if (reason.isNotEmpty)
                                Text(
                                  reason,
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMedium),
                                ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isLatest ? const Color(0xFFDCFCE7) : const Color(0xFFE2E8F0),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            isLatest ? 'Current' : 'Previous',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: isLatest ? const Color(0xFF15803D) : const Color(0xFF475569),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),

        // Action Buttons if appointment is active
        if (isUpcoming) ...[
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      _mode = AppointmentManagementMode.reschedule;
                      _errorMessage = null;
                    });
                    _loadRescheduleAvailability();
                  },
                  icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                  label: Text(PatientLocaleService().t('reschedule'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppTheme.primaryBlue),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => setState(() {
                    _mode = AppointmentManagementMode.cancel;
                    _errorMessage = null;
                  }),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: Text(PatientLocaleService().t('cancel_visit'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13), overflow: TextOverflow.ellipsis),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0x14FE3434),
                    foregroundColor: const Color(0xFFFE3434),
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(color: Color(0x40FE3434)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildDetailItem(IconData icon, String label, String value, {bool isPhone = false}) {
    return Row(
      crossAxisAlignment: isPhone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppTheme.primaryBlue),
        const SizedBox(width: 10),
        Expanded(
          child: isPhone && SingleLinePhoneText.looksLikePhoneNumber(value)
              ? SingleLinePhoneText(
                  value,
                  label: '$label: ',
                  labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppTheme.textMuted),
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                )
              : RichText(
                  text: TextSpan(
                    style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                    children: [
                      TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textMuted)),
                      TextSpan(text: value),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildStatusBadge(String status) {
    final label = BookingRulesConfig.formatAppointmentStatusLabel(status);
    final isPositive = label == 'Confirmed' || label == 'Completed';
    final isNeutralInfo = label == 'Rescheduled' || label == 'Pending';

    final bg = isPositive
        ? const Color(0xFFECFDF5)
        : isNeutralInfo
            ? const Color(0x14012A58)
            : const Color(0x14FE3434);
    final text = isPositive
        ? const Color(0xFF047857)
        : isNeutralInfo
            ? const Color(0xFF012A58)
            : const Color(0xFFFE3434);

    final localizedLabel = PatientLocaleService().formatStatus(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      child: Text(
        localizedLabel,
        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: text),
      ),
    );
  }

  // Reschedule View
  Widget _buildRescheduleContent() {
    final l10n = PatientLocaleService();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.t('select_date'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark)),
        const SizedBox(height: 8),

        SizedBox(
          height: 64,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: 14,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              final date = DateTime.now().add(Duration(days: idx + 1));
              final isSelected = date.year == _newDate.year &&
                  date.month == _newDate.month &&
                  date.day == _newDate.day;

              return InkWell(
                onTap: () {
                  setState(() {
                    _newDate = date;
                    _newTimeSlot = null;
                  });
                  _loadRescheduleAvailability(loadBlockedDates: false);
                },
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 54,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.primaryBlue
                        : (_blockedDateStrings.contains(_formatYmd(date))
                            ? const Color(0xFFFEE2E2)
                            : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isSelected
                          ? AppTheme.primaryBlue
                          : (_blockedDateStrings.contains(_formatYmd(date))
                              ? const Color(0xFFFCA5A5)
                              : const Color(0xFFE2E8F0)),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(l10n.t('day_${date.weekday}'), style: TextStyle(fontSize: 10.5, color: isSelected ? Colors.white : AppTheme.textMuted)),
                      Text(date.day.toString().padLeft(2, '0'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: isSelected ? Colors.white : AppTheme.textDark)),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),

        Text(l10n.t('select_time_slot'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark)),
        const SizedBox(height: 8),

        if (_isLoadingSlots)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else if (_rescheduleAvailability != null &&
            (_rescheduleAvailability!.isBlocked ||
                _blockedDateStrings.contains(_formatYmd(_newDate))))
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Text(
              (_rescheduleAvailability!.blockedReason ?? '').trim().isNotEmpty
                  ? (_rescheduleAvailability!.blockedReason ?? '').trim()
                  : 'Doctor is unavailable on this date. Please choose another date.',
              style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C), fontWeight: FontWeight.w600),
            ),
          )
        else if (_rescheduleAvailability != null &&
            _rescheduleAvailability!.allSlots.isEmpty &&
            _rescheduleAvailability!.availableSlots.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Text(
              'No available slots on this date. Please select another day.',
              style: TextStyle(fontSize: 12, color: Color(0xFF475569), fontWeight: FontWeight.w600),
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: (_rescheduleAvailability != null && _rescheduleAvailability!.allSlots.isNotEmpty
                    ? _rescheduleAvailability!.allSlots
                    : ((widget.appointment.assignedDoctorId ?? '').trim().isEmpty
                        ? _timeSlots
                        : (_rescheduleAvailability?.availableSlots ?? _timeSlots)))
                .map((slot) {
              final liveAvail = _rescheduleAvailability;
              final lowerSlot = slot.toLowerCase();
              final isBlockedByServer = liveAvail != null &&
                  (liveAvail.isBlocked ||
                      liveAvail.bookedSlots.any((b) => b.toLowerCase() == lowerSlot) ||
                      liveAvail.blockedSlots.any((b) =>
                          (b['startTime'] ?? b['slot'] ?? '').toString().toLowerCase() == lowerSlot) ||
                      (liveAvail.availableSlots.isNotEmpty &&
                          !liveAvail.availableSlots.any((a) => a.toLowerCase() == lowerSlot)));
              final isBooked = isBlockedByServer || _isSlotBooked(slot);
              final isSelected = _newTimeSlot == slot;

              return InkWell(
                onTap: isBooked ? null : () => setState(() => _newTimeSlot = slot),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: isBooked ? const Color(0xFFF1F5F9) : isSelected ? AppTheme.primaryBlue : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: isBooked ? const Color(0xFFE2E8F0) : isSelected ? AppTheme.primaryBlue : const Color(0xFFCBD5E1)),
                  ),
                  child: Text(
                    l10n.formatTimeSlot(slot),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: isBooked ? const Color(0xFF94A3B8) : isSelected ? Colors.white : AppTheme.textDark,
                      decoration: isBooked ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _mode = AppointmentManagementMode.details),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(l10n.t('back_btn'), style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: _newTimeSlot == null || _isProcessing ? null : _handleReschedule,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: _isProcessing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Text(l10n.t('reschedule_visit'), style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // Cancel View
  Widget _buildCancelContent() {
    final l10n = PatientLocaleService();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0x14FE3434),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0x14FE3434)),
          ),
          child: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Color(0xFFFE3434), size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l10n.t('cancel_visit_confirm_msg'),
                  style: const TextStyle(fontSize: 12, color: Color(0xFFFE3434)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => setState(() => _mode = AppointmentManagementMode.details),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: Text(l10n.t('keep_visit'), style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: _isProcessing ? null : _handleCancel,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFE3434),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                child: _isProcessing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                    : Text(l10n.t('confirm_cancel_visit'), style: const TextStyle(fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _handleReschedule() async {
    if (_newTimeSlot == null) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final res = await _patientService.rescheduleAppointment(
        appointmentId: widget.appointment.id,
        date: _newDate.toIso8601String(),
        timeSlot: _newTimeSlot!,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        Navigator.of(context).pop();
        widget.onUpdated?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(PatientLocaleService().t('appointment_rescheduled_msg')), backgroundColor: AppTheme.gsNavy),
        );
      } else {
        setState(() {
          _isProcessing = false;
          _errorMessage = res['message']?.toString() ?? 'Failed to reschedule appointment.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Error rescheduling: $e';
      });
    }
  }

  Future<void> _handleCancel() async {
    if (_isProcessing) return;
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });

    try {
      final res = await _patientService.cancelAppointment(widget.appointment.id);
      if (!mounted) return;

      if (res['success'] == true) {
        Navigator.of(context).pop();
        widget.onUpdated?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(PatientLocaleService().t('appointment_cancelled_msg')), backgroundColor: const Color(0xFF64748B)),
        );
      } else {
        setState(() {
          _isProcessing = false;
          _errorMessage = res['message']?.toString() ?? 'Failed to cancel appointment.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Error cancelling: $e';
      });
    }
  }

  Future<void> _handleDelayChoice(String action, {bool popAfter = true}) async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    try {
      final res = await _patientService.submitPatientDelayResponse(
        appointmentId: widget.appointment.id,
        action: action,
      );
      if (!mounted) return;
      setState(() => _isProcessing = false);
      if (res['success'] == true) {
        widget.onUpdated?.call();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Response saved.'),
            backgroundColor: AppTheme.gsNavy,
          ),
        );
        if (popAfter) Navigator.of(context).pop();
      } else {
        setState(() => _errorMessage = res['message']?.toString() ?? 'Failed to submit response.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _errorMessage = 'Failed to submit response: $e';
      });
    }
  }

  Future<void> _handleSwitchDoctorSuggestions() async {
    setState(() {
      _isProcessing = true;
      _errorMessage = null;
    });
    final res = await _patientService.submitPatientDelayResponse(
      appointmentId: widget.appointment.id,
      action: 'SWITCH_DOCTOR',
    );
    if (!mounted) return;
    setState(() => _isProcessing = false);
    final alts = (res['alternateDoctors'] is List)
        ? (res['alternateDoctors'] as List).whereType<Map>().toList()
        : const <Map>[];
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          alts.isNotEmpty
              ? '${alts.length} alternate doctor(s) available: ${alts.take(2).map((d) => d['name']).join(', ')}'
              : 'You can browse alternate available doctors in Find Doctors.',
        ),
        backgroundColor: AppTheme.gsNavy,
      ),
    );
  }
}

