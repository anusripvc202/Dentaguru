import 'package:flutter/material.dart';
import '../models/doctor_availability.dart';
import '../services/patient_problem_service.dart';
import '../theme/app_theme.dart';

/// Shared real-time Doctor Availability & Smart Time Slot selector used across:
/// - Patient-to-Patient Referral Wizard (Step 3: Date & Time)
/// - Admin Doctor Assignment Wizard (Step 3: Date & Time)
/// Reuses the existing `/api/v1/doctor-availability` Smart Scheduling Engine directly.
class ReferralSlotSelectorPanel extends StatefulWidget {
  final DoctorModel doctor;
  final String? clinicNameOverride;
  final DateTime selectedDate;
  final String? selectedTimeSlot;
  final String consultationMode;
  final String? slotConflictWarning;
  final Future<DoctorAvailabilityModel?> Function(
    String doctorId,
    DateTime date,
    String consultationMode,
  )? availabilityLoader;
  final Future<List<DoctorAvailabilityModel>> Function(String doctorId)? blockedDatesLoader;
  final ValueChanged<DateTime> onDateChanged;
  final ValueChanged<String?> onTimeSlotChanged;
  final ValueChanged<String> onConsultationModeChanged;
  final ValueChanged<DoctorAvailabilityModel?>? onAvailabilityLoaded;

  const ReferralSlotSelectorPanel({
    super.key,
    required this.doctor,
    this.clinicNameOverride,
    required this.selectedDate,
    required this.selectedTimeSlot,
    required this.consultationMode,
    this.slotConflictWarning,
    this.availabilityLoader,
    this.blockedDatesLoader,
    required this.onDateChanged,
    required this.onTimeSlotChanged,
    required this.onConsultationModeChanged,
    this.onAvailabilityLoaded,
  });

  @override
  State<ReferralSlotSelectorPanel> createState() => ReferralSlotSelectorPanelState();
}

class ReferralSlotSelectorPanelState extends State<ReferralSlotSelectorPanel> {
  final PatientProblemService _service = PatientProblemService();
  bool _isLoading = false;
  String? _loadError;
  DoctorAvailabilityModel? _availability;
  Set<String> _blockedDateYmds = {};
  int _loadEpoch = 0;

  @override
  void initState() {
    super.initState();
    refreshAvailability();
  }

  @override
  void didUpdateWidget(covariant ReferralSlotSelectorPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final docChanged = oldWidget.doctor.id != widget.doctor.id;
    final dateChanged = _toYmd(oldWidget.selectedDate) != _toYmd(widget.selectedDate);
    final modeChanged = oldWidget.consultationMode != widget.consultationMode;
    if (docChanged || dateChanged || modeChanged) {
      refreshAvailability();
    }
  }

  static String _toYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// Refreshes real-time availability from backend Smart Time Slots and validates
  /// whether the currently selected slot is still available.
  Future<DoctorAvailabilityModel?> refreshAvailability() async {
    final epoch = ++_loadEpoch;
    final docId = widget.doctor.id.trim().isNotEmpty ? widget.doctor.id.trim() : widget.doctor.userId.trim();
    if (docId.isEmpty) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _availability = null;
          _loadError = 'Select a doctor to load live availability.';
        });
      }
      return null;
    }

    if (mounted) {
      setState(() {
        _isLoading = true;
        _loadError = null;
      });
    }

    try {
      final availFuture = widget.availabilityLoader != null
          ? widget.availabilityLoader!(docId, widget.selectedDate, widget.consultationMode)
          : _service.getDoctorAvailability(
              docId,
              widget.selectedDate,
              consultationType: widget.consultationMode,
            );
      final blockedFuture = widget.blockedDatesLoader != null
          ? widget.blockedDatesLoader!(docId)
          : _service.getBlockedDates(docId);

      final avail = await availFuture;
      final blocked = await blockedFuture.catchError((_) => const <DoctorAvailabilityModel>[]);

      if (!mounted || epoch != _loadEpoch) return avail;

      final blockedSet = blocked.map((b) => b.date.split('T').first.trim()).where((s) => s.isNotEmpty).toSet();

      // If currently chosen slot is no longer available in live schedule, clear it cleanly
      final currentSlot = widget.selectedTimeSlot?.trim();
      final availableList = avail?.availableSlots ?? const <String>[];
      final slotStillAvailable = currentSlot != null &&
          currentSlot.isNotEmpty &&
          availableList.any((s) => s.trim().toLowerCase() == currentSlot.toLowerCase());
      if (currentSlot != null && currentSlot.isNotEmpty && !slotStillAvailable) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onTimeSlotChanged(null);
        });
      }

      setState(() {
        _isLoading = false;
        _availability = avail;
        _blockedDateYmds = blockedSet;
        _loadError = avail == null ? 'Could not load doctor availability. Please retry.' : null;
      });
      widget.onAvailabilityLoaded?.call(avail);
      return avail;
    } catch (_) {
      if (!mounted || epoch != _loadEpoch) return null;
      setState(() {
        _isLoading = false;
        _loadError = 'Unable to fetch live availability. Check connection and retry.';
      });
      return null;
    }
  }

  List<DateTime> _buildUpcomingDates() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return List.generate(14, (i) => today.add(Duration(days: i)));
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doctor;
    final supportsInPerson = doc.supportsInPersonConsultation;
    final supportsOnline = doc.supportsOnlineConsultation;
    final clinicLabel = (widget.clinicNameOverride ?? '').trim().isNotEmpty
        ? widget.clinicNameOverride!.trim()
        : (doc.clinicName.trim().isNotEmpty ? doc.clinicName.trim() : 'Partner Clinic');

    final dates = _buildUpcomingDates();
    final selectedYmd = _toYmd(widget.selectedDate);
    final avail = _availability;

    final allSlots = avail != null
        ? (avail.allSlots.isNotEmpty ? avail.allSlots : avail.availableSlots)
        : const <String>[];
    final availableSet = (avail?.availableSlots ?? const <String>[])
        .map((s) => s.trim().toLowerCase())
        .toSet();
    final bookedSet = (avail?.bookedSlots ?? const <String>[])
        .map((s) => s.trim().toLowerCase())
        .toSet();
    final lockedSet = (avail?.lockedSlots ?? const <String>[])
        .map((s) => s.trim().toLowerCase())
        .toSet();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Selected Doctor + Clinic Summary Banner
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.gsNavy.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppTheme.gsNavy.withValues(alpha: 0.18)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: AppTheme.gsNavy,
                child: const Icon(Icons.medical_services_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.name.isNotEmpty ? doc.name : 'Selected Doctor',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                        color: AppTheme.textDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${doc.specialty} • $clinicLabel',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    if (doc.clinicAddress.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        doc.clinicAddress.trim(),
                        style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                key: const Key('referral_refresh_availability_btn'),
                tooltip: 'Refresh Live Availability',
                onPressed: _isLoading ? null : refreshAvailability,
                icon: _isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                      )
                    : const Icon(Icons.refresh_rounded, size: 20, color: AppTheme.gsNavy),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Consultation Mode Selector
        const Text(
          'Consultation Mode',
          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: _buildModeButton(
                key: const Key('referral_mode_in_person'),
                label: supportsInPerson ? 'In-Person' : 'In-Person (Off)',
                icon: Icons.local_hospital_rounded,
                selected: widget.consultationMode == 'In-Person',
                enabled: supportsInPerson,
                onTap: () => widget.onConsultationModeChanged('In-Person'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildModeButton(
                key: const Key('referral_mode_online'),
                label: supportsOnline ? 'Online' : 'Online (Off)',
                icon: Icons.videocam_rounded,
                selected: widget.consultationMode == 'Online',
                enabled: supportsOnline,
                onTap: () => widget.onConsultationModeChanged('Online'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Date Selection Header + Calendar Picker Trigger
        Row(
          children: [
            const Expanded(
              child: Text(
                'Select Preferred Date',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: widget.selectedDate.isBefore(DateTime(now.year, now.month, now.day))
                      ? DateTime(now.year, now.month, now.day)
                      : widget.selectedDate,
                  firstDate: DateTime(now.year, now.month, now.day),
                  lastDate: now.add(const Duration(days: 60)),
                );
                if (picked != null) {
                  widget.onDateChanged(picked);
                }
              },
              icon: const Icon(Icons.calendar_month_rounded, size: 16),
              label: const Text('Calendar', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.gsNavy,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Horizontal 14-day Date Selector Strip
        SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: dates.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, idx) {
              final d = dates[idx];
              final ymd = _toYmd(d);
              final isSelected = ymd == selectedYmd;
              final isBlockedDate = _blockedDateYmds.contains(ymd);
              return InkWell(
                key: Key('referral_date_chip_$ymd'),
                onTap: () => widget.onDateChanged(d),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 60,
                  padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.gsNavy
                        : (isBlockedDate ? const Color(0xFFFEF2F2) : Colors.white),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isSelected
                          ? AppTheme.gsNavy
                          : (isBlockedDate ? AppTheme.gsRed.withValues(alpha: 0.45) : const Color(0xFFCBD5E1)),
                      width: isSelected ? 1.6 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _weekdays[d.weekday - 1],
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: isSelected ? Colors.white70 : AppTheme.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${d.day}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: isSelected
                              ? Colors.white
                              : (isBlockedDate ? AppTheme.gsRed : AppTheme.textDark),
                        ),
                      ),
                      Text(
                        isBlockedDate ? 'Off' : _months[d.month - 1],
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: isSelected
                              ? Colors.white70
                              : (isBlockedDate ? AppTheme.gsRed : AppTheme.textMuted),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        // Conflict Warning Banner (if slot became unavailable)
        if (widget.slotConflictWarning != null && widget.slotConflictWarning!.trim().isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.gsRed.withValues(alpha: 0.4)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.warning_amber_rounded, color: AppTheme.gsRed, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.slotConflictWarning!,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsRed),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Schedule Hours / Duration / Buffer Info Pill
        if (avail != null && !avail.isBlocked && avail.isWorkingDay && avail.modeEnabled) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.schedule_rounded, size: 14, color: AppTheme.gsNavy),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Hours: ${avail.startTime} – ${avail.endTime}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                Text(
                  '${avail.consultationDurationMinutes}m slot (+${avail.bufferMinutes}m buffer)',
                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                ),
                Text(
                  '${avail.availableSlots.length} available',
                  style: const TextStyle(fontSize: 11, color: Color(0xFF047857), fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Time Slots Header + Legend
        Row(
          children: [
            const Expanded(
              child: Text(
                'Available Time Slots',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
              ),
            ),
            if (!_isLoading && avail != null)
              Text(
                '${avail.availableSlots.length} open',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF047857)),
              ),
          ],
        ),
        const SizedBox(height: 8),

        if (_isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(strokeWidth: 2.5, color: AppTheme.gsNavy),
                  SizedBox(height: 8),
                  Text('Loading real-time doctor availability...', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                ],
              ),
            ),
          )
        else if (_loadError != null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.gsRed.withValues(alpha: 0.3)),
            ),
            child: Column(
              children: [
                Text(_loadError!, style: const TextStyle(fontSize: 12, color: AppTheme.gsRed), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: refreshAvailability,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Retry'),
                ),
              ],
            ),
          )
        else if (avail == null || avail.isBlocked || !avail.isWorkingDay || !avail.modeEnabled || avail.dailyLimitReached)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              children: [
                const Icon(Icons.event_busy_rounded, color: AppTheme.gsRed, size: 28),
                const SizedBox(height: 6),
                Text(
                  avail?.blockedReason?.trim().isNotEmpty == true
                      ? avail!.blockedReason!
                      : (avail != null && !avail.modeEnabled)
                          ? 'Doctor does not offer ${widget.consultationMode} consultations on this day.'
                          : (avail != null && avail.dailyLimitReached)
                              ? 'Daily appointment limit reached for this date.'
                              : 'Doctor is unavailable on this date. Please select another date.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                ),
              ],
            ),
          )
        else if (allSlots.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Text(
              'No appointment slots are available for this date. Please select another date or consultation mode.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
            ),
          )
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: allSlots.map((slot) {
              final cleanLower = slot.trim().toLowerCase();
              final isAvailable = availableSet.contains(cleanLower);
              final isBooked = bookedSet.contains(cleanLower);
              final isLocked = lockedSet.contains(cleanLower);
              final isSelected = isAvailable &&
                  widget.selectedTimeSlot != null &&
                  widget.selectedTimeSlot!.trim().toLowerCase() == cleanLower;

              return InkWell(
                key: Key('referral_slot_${slot.replaceAll(' ', '_')}'),
                onTap: isAvailable ? () => widget.onTimeSlotChanged(slot) : null,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.gsNavy
                        : (isAvailable ? Colors.white : const Color(0xFFF1F5F9)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isSelected
                          ? AppTheme.gsNavy
                          : (isAvailable ? const Color(0xFFCBD5E1) : const Color(0xFFE2E8F0)),
                      width: isSelected ? 1.8 : 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        slot,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                          color: isSelected
                              ? Colors.white
                              : (isAvailable ? AppTheme.textDark : const Color(0xFF94A3B8)),
                          decoration: isAvailable ? null : TextDecoration.lineThrough,
                        ),
                      ),
                      if (!isAvailable)
                        Text(
                          isBooked ? 'Booked' : (isLocked ? 'Reserved' : 'Unavailable'),
                          style: const TextStyle(fontSize: 9.5, color: Color(0xFF94A3B8), fontWeight: FontWeight.w600),
                        ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          if (avail.availableSlots.isEmpty) ...[
            const SizedBox(height: 8),
            const Text(
              'All slots on this date are booked or unavailable. Please pick another date.',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.gsRed),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildModeButton({
    required Key key,
    required String label,
    required IconData icon,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: !enabled
              ? const Color(0xFFF1F5F9)
              : (selected ? AppTheme.gsNavy : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: !enabled
                ? const Color(0xFFE2E8F0)
                : (selected ? AppTheme.gsNavy : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: !enabled
                  ? const Color(0xFF94A3B8)
                  : (selected ? Colors.white : AppTheme.gsNavy),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: !enabled
                      ? const Color(0xFF94A3B8)
                      : (selected ? Colors.white : AppTheme.textDark),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
