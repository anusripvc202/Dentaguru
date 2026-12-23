import 'package:flutter/material.dart';
import '../../../../core/widgets/gs_cached_network_image.dart';
import '../../../../core/constants/booking_rules_config.dart';
import '../../../../core/constants/permissions.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/models/doctor_availability.dart';
import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/utils/clinic_directions_helper.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../admin/presentation/widgets/doctor_slot_management_dialog.dart';

class DoctorProfileScreen extends StatefulWidget {
  final DoctorModel doctor;
  final bool isAdminView;
  final bool isClinicView;
  final bool isDoctorView;
  final VoidCallback? onAdminEditDoctor;
  final VoidCallback? onAdminDeleteDoctor;
  final VoidCallback? onAdminAssignDoctor;
  final VoidCallback? onClinicRemoveDoctor;
  final VoidCallback? onDoctorReferPatient;

  const DoctorProfileScreen({
    super.key,
    required this.doctor,
    this.isAdminView = false,
    this.isClinicView = false,
    this.isDoctorView = false,
    this.onAdminEditDoctor,
    this.onAdminDeleteDoctor,
    this.onAdminAssignDoctor,
    this.onClinicRemoveDoctor,
    this.onDoctorReferPatient,
  });

  @override
  State<DoctorProfileScreen> createState() => _DoctorProfileScreenState();
}

class _DoctorProfileScreenState extends State<DoctorProfileScreen> {
  final PatientProblemService _patientService = PatientProblemService();

  late DateTime _selectedDate;
  late List<DateTime> _availableDates;
  final Map<String, DoctorAvailabilityModel> _configuredDateMap = {};

  DoctorAvailabilityModel? _currentAvailability;
  bool _isLoadingSlots = false;
  String? _selectedTimeSlot;

  String _selectedTreatment = 'General Consultation';
  String _selectedConsultationMode = 'In-Person';
  final TextEditingController _symptomsController = TextEditingController();
  bool _isBooking = false;
  bool _isUnavailableFromBackend = false;
  Map<String, String>? _lastConfirmedBooking;

  static const Color _successGreen = Color(0xFF012A58);
  static const LinearGradient _primaryGradient = LinearGradient(
    colors: [AppTheme.primaryBlue, AppTheme.primaryBlueDark],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  List<String> get _treatmentOptions {
    final options = MedicalSpecialtyModel.getConsultationTypesForSpecialty(
      widget.doctor.specialty,
      specialties: _patientService.specialties,
    );
    if (!options.contains(_selectedTreatment)) {
      return [_selectedTreatment, ...options];
    }
    return options;
  }

  static const List<String> _weekdayNames = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static const List<String> _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String get _effectiveDoctorId {
    if (widget.doctor.id.trim().isNotEmpty) return widget.doctor.id.trim();
    if (widget.doctor.userId.trim().isNotEmpty) return widget.doctor.userId.trim();
    return widget.doctor.email.trim();
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _selectedDate = today;
    _availableDates = List.generate(
      14,
      (index) => today.add(Duration(days: index)),
    );
    _patientService.addListener(_onServiceChanged);
    _initializeAvailability();
    if (!widget.isAdminView && !widget.isClinicView && !widget.isDoctorView) {
      _verifyDoctorAvailabilityLive();
    }
  }

  Future<void> _verifyDoctorAvailabilityLive() async {
    final docId = _effectiveDoctorId;
    if (docId.isEmpty) return;
    final res = await ApiService().fetchDoctorById(docId);
    if (!mounted) return;
    if (res['unavailable'] == true || res['isAvailable'] == false) {
      setState(() {
        _isUnavailableFromBackend = true;
      });
    } else if (res['success'] == true && res['isAvailable'] == true) {
      setState(() {
        _isUnavailableFromBackend = false;
      });
    }
  }

  @override
  void dispose() {
    _patientService.removeListener(_onServiceChanged);
    _symptomsController.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  String _formatDateIso(DateTime date) {
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  String _formatReadableDate(DateTime date) {
    final dayName = _weekdayNames[date.weekday - 1];
    final monthName = _monthNames[date.month - 1];
    return '$dayName, ${date.day} $monthName ${date.year}';
  }

  Future<void> _initializeAvailability() async {
    await _loadConfiguredDates();
    await _loadAvailabilityForDate(_selectedDate);
  }

  Future<void> _loadConfiguredDates() async {
    try {
      final list = await _patientService.getDoctorConfiguredAvailabilities(_effectiveDoctorId);
      final blockedList = await _patientService.getBlockedDates(_effectiveDoctorId);
      if (!mounted) return;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      setState(() {
        for (final item in [...list, ...blockedList]) {
          if (item.date.isNotEmpty) {
            final cleanStr = item.date.split('T').first;
            _configuredDateMap[cleanStr] = item;
            final parsed = DateTime.tryParse(cleanStr);
            if (parsed != null) {
              final cleanDate = DateTime(parsed.year, parsed.month, parsed.day);
              if (!cleanDate.isBefore(today)) {
                final exists = _availableDates.any(
                  (d) => d.year == cleanDate.year && d.month == cleanDate.month && d.day == cleanDate.day,
                );
                if (!exists) {
                  _availableDates.add(cleanDate);
                }
              }
            }
          }
        }
        _availableDates.sort((a, b) => a.compareTo(b));
      });
    } catch (_) {}
  }

  Future<void> _loadAvailabilityForDate(DateTime date) async {
    if (!mounted) return;
    setState(() {
      _isLoadingSlots = true;
      _selectedTimeSlot = null;
    });

    try {
      final avail = await _patientService.getDoctorAvailability(
        _effectiveDoctorId,
        date,
        consultationType: _selectedConsultationMode,
      );
      if (!mounted) return;
      setState(() {
        _currentAvailability = avail;
        _configuredDateMap[_formatDateIso(date)] = avail;
        _isLoadingSlots = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingSlots = false;
      });
    }
  }

  Future<void> _pickCustomDate() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(today) ? today : _selectedDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 90)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppTheme.primaryBlue,
              onPrimary: Colors.white,
              onSurface: AppTheme.textDark,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null && mounted) {
      final cleanPicked = DateTime(picked.year, picked.month, picked.day);
      setState(() {
        final exists = _availableDates.any(
          (d) => d.year == cleanPicked.year && d.month == cleanPicked.month && d.day == cleanPicked.day,
        );
        if (!exists) {
          _availableDates.add(cleanPicked);
          _availableDates.sort((a, b) => a.compareTo(b));
        }
        _selectedDate = cleanPicked;
      });
      await _loadAvailabilityForDate(cleanPicked);
    }
  }

  String _buildDoctorBio(DoctorModel doc) {
    if (doc.bio.trim().isNotEmpty) {
      return doc.bio.trim();
    }
    final parts = <String>[];
    final expText = doc.experienceYears > 0 ? '${doc.experienceYears}+ years of clinical experience' : 'extensive clinical experience';
    final specText = doc.specialty.trim().isNotEmpty ? doc.specialty.trim() : 'General Medicine';
    final qualText = doc.qualification.trim().isNotEmpty ? ' (${doc.qualification.trim()})' : '';
    parts.add('${doc.name}$qualText is a verified $specText specialist with $expText.');

    if (doc.clinicName.trim().isNotEmpty) {
      final loc = doc.city.trim().isNotEmpty ? ' in ${doc.city.trim()}' : '';
      parts.add('Currently practicing at ${doc.clinicName.trim()}$loc.');
    } else if (doc.city.trim().isNotEmpty) {
      parts.add('Providing comprehensive $specText care in ${doc.city.trim()}.');
    }

    if (doc.languages.isNotEmpty) {
      parts.add('Consultations available in ${doc.languages.join(', ')}.');
    }
    return parts.join(' ');
  }

  Future<void> _handleBookAppointment() async {
    if (_isBooking) return;

    final selectedSlot = _selectedTimeSlot;
    if (selectedSlot == null || selectedSlot.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_tr('select_slot_error', 'Please select an available time slot before booking.')),
          backgroundColor: AppTheme.brandOrange,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final avail = _currentAvailability;
    if (avail != null) {
      final isBooked = avail.bookedSlots.any((b) => b.toLowerCase() == selectedSlot.toLowerCase());
      if (avail.isBlocked || isBooked) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_tr('slot_not_available_err', 'This time slot is not available. Please select an available slot.')),
            backgroundColor: AppTheme.statusCancelText,
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    setState(() => _isBooking = true);

    try {
      final dateStr = _formatDateIso(_selectedDate);
      final res = await _patientService.bookAppointment(
        dentistId: _effectiveDoctorId,
        clinicId: widget.doctor.clinicName,
        date: dateStr,
        timeSlot: selectedSlot,
        treatment: _selectedTreatment,
        consultationMode: _selectedConsultationMode,
        symptoms: _symptomsController.text.trim(),
      );

      if (!mounted) return;

      if (res['success'] == true) {
        final readableDate = _formatReadableDate(_selectedDate);
        setState(() {
          _isBooking = false;
          _lastConfirmedBooking = {
            'doctorName': widget.doctor.name,
            'specialty': widget.doctor.specialty,
            'clinic': widget.doctor.clinicName,
            'date': readableDate,
            'timeSlot': selectedSlot,
            'treatment': _selectedTreatment,
          };
          _selectedTimeSlot = null;
        });

        await _loadAvailabilityForDate(_selectedDate);
        if (!mounted) return;
        _showBookingSuccessDialog(
          doctorName: widget.doctor.name,
          dateLabel: readableDate,
          timeSlot: selectedSlot,
          treatment: _selectedTreatment,
        );
      } else {
        setState(() => _isBooking = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message']?.toString() ?? 'Unable to book appointment. Please try another slot.'),
            backgroundColor: AppTheme.statusCancelText,
            behavior: SnackBarBehavior.floating,
          ),
        );
        await _loadAvailabilityForDate(_selectedDate);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBooking = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to book appointment: $e'),
          backgroundColor: AppTheme.statusCancelText,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showBookingSuccessDialog({
    required String doctorName,
    required String dateLabel,
    required String timeSlot,
    required String treatment,
  }) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: _successGreen.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_circle_rounded,
                color: _successGreen,
                size: 40,
              ),
            ),
            const SizedBox(height: 16),
            Text(_tr('appointment_booked_title', 'Appointment Booked!'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Your appointment with $doctorName has been scheduled.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textMedium,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildConfirmationDetailRow(Icons.person_rounded, 'Doctor', doctorName),
                  const SizedBox(height: 8),
                  _buildConfirmationDetailRow(Icons.calendar_today_rounded, 'Date', dateLabel),
                  const SizedBox(height: 8),
                  _buildConfirmationDetailRow(Icons.access_time_filled_rounded, 'Time Slot', timeSlot),
                  const SizedBox(height: 8),
                  _buildConfirmationDetailRow(Icons.medical_services_rounded, 'Consultation', treatment),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(_tr('done', 'Done'),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppTheme.primaryBlue,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmationDetailRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppTheme.primaryBlue),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textMedium,
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppTheme.textDark,
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  bool get _isPatientMode => !widget.isAdminView && !widget.isClinicView && !widget.isDoctorView;

  String _tr(String key, String fallback) =>
      _isPatientMode ? PatientLocaleService().t(key) : fallback;

  @override
  Widget build(BuildContext context) {
    if (_isPatientMode) {
      return PatientLocaleScope(
        child: Builder(
          builder: (ctx) => _buildScaffold(ctx),
        ),
      );
    }
    return _buildScaffold(context);
  }

  Widget _buildScaffold(BuildContext context) {
    final latestDoc = _patientService.allDoctors.cast<DoctorModel?>().firstWhere(
          (d) => d != null && (d.id == widget.doctor.id || (widget.doctor.userId.isNotEmpty && d.userId == widget.doctor.userId)),
          orElse: () => null,
        ) ??
        widget.doctor;
    final doc = latestDoc;
    final isDoctorSession = _patientService.isCurrentSessionDoctor;
    final isOwnDoctorProfile = isDoctorSession && _patientService.isDoctorOwnProfile(doc);
    final isFav = isDoctorSession
        ? _patientService.isDoctorFavouriteSpecialist(doc)
        : _patientService.isDoctorAdded(doc.id.isNotEmpty ? doc.id : doc.userId);
    final isAvailableStatus = doc.isAvailable && !_isUnavailableFromBackend;
    final hideDetailsForPatient =
        !widget.isAdminView && !widget.isClinicView && !widget.isDoctorView && !isAvailableStatus;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leadingWidth: 110,
        leading: InkWell(
          key: const Key('back_to_find_doctors_button'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.of(context).pop(),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: AppTheme.textDark),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    _tr('back_btn', 'Back'),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        title: Text(
          widget.isAdminView
              ? 'Doctor Profile (Admin)'
              : ((widget.isClinicView || widget.isDoctorView)
                  ? 'Doctor Profile'
                  : _tr('doctor_profile', 'Doctor Details')),
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppTheme.textDark,
          ),
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (!widget.isAdminView && !widget.isClinicView && !hideDetailsForPatient && !isOwnDoctorProfile)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton(
                key: Key('doctor_profile_heart_btn_${doc.id}'),
                tooltip: isFav
                    ? _tr('remove_favourite_doctor', 'Remove from Favourites')
                    : _tr('add_favourite_doctor', 'Add to Favourites'),
                onPressed: () async {
                  if (isDoctorSession) {
                    final ok = await _patientService.toggleDoctorFavouriteSpecialist(doc);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? (isFav
                                  ? 'Removed ${doc.displayFullName} from My Favourite Doctors.'
                                  : 'Added ${doc.displayFullName} to My Favourite Doctors.')
                              : (_patientService.lastDoctorFavouriteActionError ??
                                  'Could not update My Favourite Doctors. Please try again.'),
                        ),
                        backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  } else {
                    if (isFav) {
                      await _patientService.removeDoctorFromMyDoctors(doc);
                    } else {
                      await _patientService.addDoctorToMyDoctors(doc);
                    }
                  }
                },
                icon: Icon(
                  isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  color: isFav ? AppTheme.statusCancelText : AppTheme.textMedium,
                ),
              ),
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: Colors.grey.shade200),
        ),
      ),
      body: SafeArea(
        child: hideDetailsForPatient
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Container(
                      key: const Key('doctor_unavailable_state'),
                      padding: const EdgeInsets.all(28),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: const BoxDecoration(
                              color: Color(0xFFF1F5F9),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.event_busy_rounded,
                              size: 32,
                              color: Color(0xFF475569),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(_tr('doctor_currently_unavailable', 'Doctor is currently unavailable'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'This doctor has turned off availability and is not accepting new bookings at the moment. Your existing appointments and medical records remain safely preserved.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Color(0xFF475569),
                              height: 1.45,
                            ),
                          ),
                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back_rounded, size: 18),
                              label: Text(_tr('browse_available_doctors', 'Browse Available Doctors')),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.gsNavy,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            : Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDoctorHeroCard(doc, isAvailableStatus, isFav),
                  if (widget.isAdminView) ...[
                    const SizedBox(height: 18),
                    _buildAdminManagementCard(doc),
                  ] else if (widget.isClinicView) ...[
                    const SizedBox(height: 18),
                    _buildClinicManagementCard(doc),
                  ],
                  const SizedBox(height: 18),
                  _buildAboutAndCredentialsCard(doc),
                  const SizedBox(height: 18),
                  _buildClinicAndContactCard(doc),
                  const SizedBox(height: 18),
                  if (!widget.isDoctorView) ...[
                    if (_lastConfirmedBooking != null) ...[
                      _buildConfirmedBookingBanner(_lastConfirmedBooking!),
                      const SizedBox(height: 18),
                    ],
                    _buildAppointmentAvailabilitySection(doc),
                  ] else if (widget.onDoctorReferPatient != null) ...[
                    SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: ElevatedButton.icon(
                        key: const Key('doctor_profile_refer_patient_btn'),
                        onPressed: widget.onDoctorReferPatient,
                        icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                        label: const Text(
                          'Refer Patient',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.gsNavy,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDoctorHeroCard(DoctorModel doc, bool isAvailableStatus, bool isFav) {
    final cleanName = doc.name.replaceAll('Dr. ', '').replaceAll('Dr.', '').trim();
    final initial = cleanName.isNotEmpty ? cleanName[0].toUpperCase() : 'D';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Circular Doctor Profile Image
              Stack(
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: !doc.hasProfileImage ? _primaryGradient : null,
                      color: doc.hasProfileImage ? AppTheme.gsNavy.withValues(alpha: 0.08) : null,
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.primaryBlue.withValues(alpha: 0.16),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    alignment: Alignment.center,
                    child: ClipOval(
                      child: (doc.photoBytes != null && doc.photoBytes!.isNotEmpty)
                          ? Image.memory(
                              doc.photoBytes!,
                              key: Key('doctor_profile_avatar_memory_${doc.id}'),
                              width: 84,
                              height: 84,
                              fit: BoxFit.cover,
                            )
                          : (doc.profileImageUrl != null && doc.profileImageUrl!.trim().isNotEmpty)
                              ? GsCachedNetworkImage(
                                  key: Key('doctor_profile_avatar_network_${doc.id}'),
                                  imageUrl: doc.profileImageUrl!.trim(),
                                  width: 84,
                                  height: 84,
                                  fit: BoxFit.cover,
                                  errorWidget: Container(
                                    width: 84,
                                    height: 84,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: _primaryGradient,
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      initial,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 32,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                )
                              : Text(
                                  initial,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 32,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    right: 0,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.verified_rounded,
                        size: 18,
                        color: AppTheme.primaryBlue,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              // Doctor Name, Specialization, Qualification & Status
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      doc.displayFullName,
                      key: Key('doctor_profile_full_name_${doc.id}'),
                      style: const TextStyle(
                        fontSize: 20,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      softWrap: true,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: isAvailableStatus
                                ? _successGreen.withValues(alpha: 0.1)
                                : AppTheme.brandOrange.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            doc.status.isNotEmpty ? doc.status : 'Available',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isAvailableStatus ? _successGreen : AppTheme.brandOrange,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            doc.specialty.isNotEmpty ? doc.specialty : 'General Dentistry',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryBlue,
                            ),
                            softWrap: true,
                          ),
                        ),
                      ],
                    ),
                    if (doc.qualification.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Icon(Icons.school_rounded, size: 15, color: AppTheme.textMedium),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              doc.qualification,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (doc.languages.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.translate_rounded, size: 15, color: AppTheme.primaryBlue),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Speaks: ${doc.languages.join(', ')}',
                              key: const Key('patient_doctor_profile_languages'),
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textMedium,
                              ),
                              maxLines: 2,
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
          const SizedBox(height: 18),
          const Divider(height: 1),
          const SizedBox(height: 16),
          // Key metrics strip: Experience
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _buildMetricPill(
                icon: Icons.workspace_premium_rounded,
                iconColor: AppTheme.primaryBlue,
                label: 'Experience',
                value: '${doc.experienceYears}+ Years',
              ),
            ],
          ),
          if (!widget.isAdminView &&
              !widget.isClinicView &&
              !(_patientService.isCurrentSessionDoctor && _patientService.isDoctorOwnProfile(doc))) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              key: Key('doctor_profile_favourite_cta_btn_${doc.id}'),
              onPressed: () async {
                if (_patientService.isCurrentSessionDoctor) {
                  final ok = await _patientService.toggleDoctorFavouriteSpecialist(doc);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        ok
                            ? (isFav
                                ? 'Removed ${doc.displayFullName} from My Favourite Doctors.'
                                : 'Added ${doc.displayFullName} to My Favourite Doctors.')
                            : (_patientService.lastDoctorFavouriteActionError ??
                                'Could not update My Favourite Doctors. Please try again.'),
                      ),
                      backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                } else {
                  if (isFav) {
                    await _patientService.removeDoctorFromMyDoctors(doc);
                  } else {
                    await _patientService.addDoctorToMyDoctors(doc);
                  }
                }
              },
              icon: Icon(
                isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 16,
                color: isFav ? AppTheme.statusCancelText : AppTheme.primaryBlue,
              ),
              label: Text(
                isFav ? 'Added to Favourites' : 'Add Favourite Doctor',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isFav ? AppTheme.textDark : AppTheme.primaryBlue,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(
                  color: isFav ? Colors.grey.shade300 : AppTheme.primaryBlue.withValues(alpha: 0.4),
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricPill({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textMedium,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAboutAndCredentialsCard(DoctorModel doc) {
    final bioText = _buildDoctorBio(doc);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_tr('about_doctor', 'About the Doctor'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            bioText,
            style: const TextStyle(
              fontSize: 13.5,
              color: AppTheme.textMedium,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (doc.qualification.trim().isNotEmpty)
                _buildInfoChip(Icons.school_outlined, 'Qualification: ${doc.qualification}'),
              _buildInfoChip(Icons.work_outline_rounded, 'Experience: ${doc.experienceYears} Years'),
              if (doc.licenseNumber.trim().isNotEmpty &&
                  doc.licenseNumber.trim().toUpperCase() != 'MED-LIC-REG' &&
                  doc.licenseNumber.trim().toUpperCase() != 'DEN-LIC-REG')
                _buildInfoChip(Icons.badge_outlined, 'Reg ID: ${doc.licenseNumber}'),
              if (doc.languages.isNotEmpty)
                _buildInfoChip(Icons.translate_rounded, 'Languages: ${doc.languages.join(', ')}'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInfoChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.primaryBlue),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textDark,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClinicAndContactCard(DoctorModel doc) {
    final locationParts = <String>[
      if (doc.city.trim().isNotEmpty) doc.city.trim(),
      if (doc.state.trim().isNotEmpty) doc.state.trim(),
      if (doc.pincode.trim().isNotEmpty) doc.pincode.trim(),
    ];
    final cityLine = locationParts.join(', ');

    void openDirections() {
      ClinicDirectionsHelper.launchDirections(
        context: context,
        latitude: doc.latitude,
        longitude: doc.longitude,
        mapsUrl: doc.resolvedMapsUrl,
        placeId: doc.placeId,
        clinicName: doc.clinicName,
        clinicAddress: doc.clinicAddress,
        city: doc.city,
        state: doc.state,
        pincode: doc.pincode,
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.local_hospital_outlined, size: 18, color: AppTheme.primaryBlue),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(_tr('clinic_contact_info', 'Clinic & Contact Information'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (doc.hasPhysicalClinicLocation)
                Container(
                  key: const Key('patient_doctor_location_indicator'),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: doc.hasCoordinates ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: doc.hasCoordinates ? const Color(0xFFBFDBFE) : const Color(0xFFCBD5E1),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        doc.hasCoordinates ? Icons.location_on_rounded : Icons.map_outlined,
                        size: 12,
                        color: doc.hasCoordinates ? AppTheme.gsNavy : const Color(0xFF475569),
                      ),
                      const SizedBox(width: 3),
                      Text(
                        doc.hasCoordinates ? 'Map Pin Verified' : 'Address Only',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: doc.hasCoordinates ? AppTheme.gsNavy : const Color(0xFF475569),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (doc.clinicName.trim().isNotEmpty)
            _buildContactRow(
              icon: Icons.business_rounded,
              label: 'Clinic Name',
              value: doc.clinicName.trim(),
            ),
          if (!widget.isAdminView && !widget.isClinicView)
            Builder(
              builder: (ctx) {
                final matchedClinic = _patientService.findClinicForDoctor(doc);
                final effectiveClinic = matchedClinic ??
                    (doc.clinicId.trim().isNotEmpty
                        ? ClinicModel(
                            id: doc.clinicId.trim(),
                            clinicName: doc.clinicName.trim().isNotEmpty ? doc.clinicName.trim() : 'Clinic',
                            location: doc.clinicAddress.trim(),
                            clinicAddress: doc.clinicAddress.trim(),
                            city: doc.city.trim(),
                            state: doc.state.trim(),
                            pincode: doc.pincode.trim(),
                            phone: doc.formattedClinicContact,
                          )
                        : null);
                if (effectiveClinic == null) return const SizedBox.shrink();
                final clinicKey = effectiveClinic.id.isNotEmpty ? effectiveClinic.id : effectiveClinic.userId;
                final useDoctorClinicFav = widget.isDoctorView || _patientService.isCurrentSessionDoctor;
                final useClinicFav = !useDoctorClinicFav &&
                    (widget.isClinicView || _patientService.isCurrentSessionClinic);
                if (useClinicFav && _patientService.isOwnClinicRecord(effectiveClinic)) {
                  return const SizedBox.shrink();
                }
                final isFavClinic = useDoctorClinicFav
                    ? _patientService.isDoctorFavouriteClinic(clinicKey)
                    : (useClinicFav
                        ? _patientService.isClinicFavouriteClinic(clinicKey)
                        : _patientService.isClinicFavourite(clinicKey));
                return Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OutlinedButton.icon(
                    key: const Key('doctor_profile_fav_clinic_btn'),
                    onPressed: () async {
                      bool ok = true;
                      if (useDoctorClinicFav) {
                        ok = await _patientService.toggleDoctorFavouriteClinic(effectiveClinic);
                      } else if (useClinicFav) {
                        ok = await _patientService.toggleClinicFavouriteClinic(effectiveClinic);
                      } else if (isFavClinic) {
                        await _patientService.removeClinicFromMyFavourites(effectiveClinic);
                      } else {
                        await _patientService.addClinicToMyFavourites(effectiveClinic);
                      }
                      if (!ctx.mounted) return;
                      setState(() {});
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(
                          content: Text(
                            !ok
                                ? ((useClinicFav
                                        ? _patientService.lastClinicFavouriteClinicActionError
                                        : _patientService.lastDoctorFavouriteClinicActionError) ??
                                    'Could not update Favourite Clinics.')
                                : (isFavClinic
                                    ? '${effectiveClinic.clinicName} removed from Favourite Clinics.'
                                    : '${effectiveClinic.clinicName} added to Favourite Clinics.'),
                          ),
                          backgroundColor: ok ? AppTheme.gsNavy : AppTheme.gsRed,
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    },
                    icon: Icon(
                      isFavClinic ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                      size: 16,
                      color: isFavClinic ? AppTheme.gsRed : AppTheme.gsNavy,
                    ),
                    label: Text(
                      isFavClinic ? 'Saved in Favourite Clinics' : 'Add Clinic to Favourites',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: isFavClinic ? AppTheme.gsRed : AppTheme.gsNavy,
                      side: BorderSide(
                        color: isFavClinic
                            ? AppTheme.gsRed.withValues(alpha: 0.35)
                            : const Color(0xFFCBD5E1),
                      ),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                );
              },
            ),
          if (doc.clinicAddress.trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildContactRow(
              icon: Icons.place_outlined,
              label: 'Clinic Address',
              value: doc.clinicAddress.trim(),
            ),
          ],
          if (cityLine.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildContactRow(
              icon: Icons.location_city_rounded,
              label: 'City, State & Pincode',
              value: cityLine,
            ),
          ],
          if (doc.hasMapsLink || doc.hasCoordinates) ...[
            const SizedBox(height: 12),
            OsmLocationPreviewCard(
              key: const Key('patient_doctor_osm_preview'),
              latitude: doc.latitude,
              longitude: doc.longitude,
              mapsUrl: doc.resolvedMapsUrl,
              title: doc.clinicName.trim().isNotEmpty ? doc.clinicName.trim() : 'Clinic Location',
              subtitle: doc.clinicAddress.trim().isNotEmpty ? doc.clinicAddress.trim() : cityLine,
              mapHeight: 130,
            ),
          ],
          if (doc.hasPhysicalClinicLocation) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('patient_doctor_directions_button'),
                onPressed: openDirections,
                icon: const Icon(Icons.directions_rounded, size: 18),
                label: Text(
                  _tr('get_directions', 'Get Directions'),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          _buildContactRow(
            icon: Icons.phone_outlined,
            label: 'Clinic Contact Number',
            value: doc.displayClinicContactOrUnavailable,
          ),
          if (widget.isAdminView &&
              doc.formattedPersonalContact.isNotEmpty &&
              (doc.canViewPersonalPhone ||
                  _patientService.isAdminMode ||
                  _patientService.hasPermission(AppPermissions.doctorPersonalContactView) ||
                  _patientService.hasPermission(AppPermissions.dentistManage))) ...[
            const SizedBox(height: 10),
            _buildContactRow(
              icon: Icons.lock_outline_rounded,
              label: 'Personal Contact Number (Admin / GS Health Only)',
              value: doc.formattedPersonalContact,
            ),
          ],
          if (doc.displayEmail.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildContactRow(
              icon: Icons.email_outlined,
              label: 'Email Address',
              value: doc.displayEmail,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAdminManagementCard(DoctorModel doc) {
    return Container(
      key: const Key('admin_doctor_management_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryBlue.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.primaryBlue.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.admin_panel_settings_rounded, color: AppTheme.primaryBlue, size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Admin Doctor Management & Verification',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Manage doctor credentials, verification status, consultation slots, or remove from platform',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMedium),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (widget.onAdminEditDoctor != null)
                ElevatedButton.icon(
                  key: const Key('admin_edit_doctor_button'),
                  onPressed: widget.onAdminEditDoctor,
                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                  label: const Text('Edit Profile & Slots', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primaryBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              if (_patientService.isAdminMode && !_patientService.isSubAdminMode)
                OutlinedButton.icon(
                  key: const Key('admin_doctor_account_status_button'),
                  onPressed: () => _showAdminDoctorStatusDialog(context, doc),
                  icon: Icon(
                    doc.accountStatus.trim().toUpperCase() == 'ACTIVE'
                        ? Icons.manage_accounts_rounded
                        : Icons.lock_reset_rounded,
                    size: 16,
                  ),
                  label: Text(
                    'Account Status (${doc.accountStatus.trim().toUpperCase()})',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: doc.accountStatus.trim().toUpperCase() == 'ACTIVE'
                        ? const Color(0xFF012A58)
                        : const Color(0xFFB45309),
                    side: BorderSide(
                      color: doc.accountStatus.trim().toUpperCase() == 'ACTIVE'
                          ? const Color(0xFF012A58)
                          : const Color(0xFFD97706),
                    ),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('admin_configure_slots_button'),
                onPressed: () async {
                  await DoctorSlotManagementDialog.show(context, initialDoctor: doc);
                  if (mounted) {
                    await _initializeAvailability();
                  }
                },
                icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                label: const Text('Manage Availability Slots', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryBlue,
                  side: const BorderSide(color: AppTheme.primaryBlue),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (widget.onAdminAssignDoctor != null)
                OutlinedButton.icon(
                  key: const Key('admin_assign_doctor_button'),
                  onPressed: widget.onAdminAssignDoctor,
                  icon: const Icon(Icons.recommend_rounded, size: 16),
                  label: const Text('Suggest Doctor', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _successGreen,
                    side: const BorderSide(color: _successGreen),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              if (widget.onAdminDeleteDoctor != null)
                OutlinedButton.icon(
                  key: const Key('admin_delete_doctor_button'),
                  onPressed: widget.onAdminDeleteDoctor,
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: const Text('Remove Doctor', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFE3434),
                    side: const BorderSide(color: Color(0x40FE3434)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _showAdminDoctorStatusDialog(BuildContext context, DoctorModel doc) {
    final currentStatus = doc.accountStatus.trim().toUpperCase();
    String selectedStatus = ['ACTIVE', 'DEACTIVATED', 'SUSPENDED'].contains(currentStatus)
        ? currentStatus
        : 'ACTIVE';
    final reasonCtrl = TextEditingController();
    bool isSaving = false;
    String? errorMsg;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Text(
                'Doctor Account Status • ${doc.name}',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Certificate Verification: ${doc.verificationStatus} (unchanged by account status)',
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: selectedStatus,
                    decoration: InputDecoration(
                      labelText: 'Account Status',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE (Eligible for patients & assignments)')),
                      DropdownMenuItem(value: 'DEACTIVATED', child: Text('DEACTIVATED (Hidden & cannot receive requests)')),
                      DropdownMenuItem(value: 'SUSPENDED', child: Text('SUSPENDED (Access blocked & hidden)')),
                    ],
                    onChanged: isSaving
                        ? null
                        : (v) {
                            if (v != null) setDialogState(() => selectedStatus = v);
                          },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reasonCtrl,
                    decoration: InputDecoration(
                      labelText: 'Reason / Admin Note (Optional)',
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  if (errorMsg != null && errorMsg!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(errorMsg!, style: const TextStyle(fontSize: 12, color: Color(0xFF991B1B))),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF012A58),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: isSaving
                      ? null
                      : () async {
                          setDialogState(() {
                            isSaving = true;
                            errorMsg = null;
                          });
                          final res = await _patientService.updateAdminDoctorStatus(
                            doc.id,
                            status: selectedStatus,
                            reason: reasonCtrl.text.trim(),
                          );
                          if (res['success'] == true) {
                            if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(res['message']?.toString() ?? 'Doctor account status updated to $selectedStatus.'),
                                  backgroundColor: const Color(0xFF012A58),
                                ),
                              );
                            }
                          } else {
                            setDialogState(() {
                              isSaving = false;
                              errorMsg = res['message']?.toString() ?? 'Failed to update status.';
                            });
                          }
                        },
                  child: isSaving
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('Save Account Status'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildClinicManagementCard(DoctorModel doc) {
    final isAvailable = doc.status.toLowerCase() == 'available';

    return Container(
      key: const Key('clinic_doctor_management_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF012A58).withValues(alpha: 0.25)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF012A58).withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF012A58).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.medical_services_rounded, color: Color(0xFF012A58), size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Clinic Doctor Management',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      'Manage doctor details, configure availability slots, toggle status, or remove from clinic',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textMedium),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (widget.onAdminEditDoctor != null)
                ElevatedButton.icon(
                  key: const Key('clinic_edit_doctor_button'),
                  onPressed: widget.onAdminEditDoctor,
                  icon: const Icon(Icons.edit_note_rounded, size: 16),
                  label: const Text('Edit Doctor Details', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF012A58),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('clinic_configure_slots_button'),
                onPressed: () async {
                  await DoctorSlotManagementDialog.show(context, initialDoctor: doc);
                  if (mounted) {
                    await _initializeAvailability();
                  }
                },
                icon: const Icon(Icons.edit_calendar_rounded, size: 16),
                label: const Text('Update Availability', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF012A58),
                  side: const BorderSide(color: Color(0xFF012A58)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('clinic_toggle_doctor_status_button'),
                onPressed: () async {
                  final newStatus = isAvailable ? 'Inactive' : 'Available';
                  final result = await _patientService.updateDoctorProfessionalProfile(
                    doctorId: doc.id,
                    status: newStatus,
                  );
                  if (mounted) {
                    setState(() {});
                    final ok = result['success'] == true;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          ok
                              ? 'Doctor status updated to $newStatus'
                              : (result['message'] ?? 'Failed to update doctor status.').toString(),
                        ),
                        backgroundColor: ok ? AppTheme.gsNavy : const Color(0xFFFE3434),
                      ),
                    );
                  }
                },
                icon: Icon(isAvailable ? Icons.pause_circle_outline_rounded : Icons.play_circle_outline_rounded, size: 16),
                label: Text(
                  isAvailable ? 'Deactivate Doctor' : 'Activate Doctor',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isAvailable ? const Color(0xFFFE3434) : _successGreen,
                  side: BorderSide(color: isAvailable ? const Color(0xFFFE3434) : _successGreen),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (widget.onClinicRemoveDoctor != null)
                OutlinedButton.icon(
                  key: const Key('clinic_remove_doctor_button'),
                  onPressed: widget.onClinicRemoveDoctor,
                  icon: const Icon(Icons.person_remove_rounded, size: 16),
                  label: const Text('Remove from Clinic', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFE3434),
                    side: const BorderSide(color: Color(0x40FE3434)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildContactRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 16, color: AppTheme.primaryBlue),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textMedium,
                ),
              ),
              const SizedBox(height: 2),
              SingleLinePhoneText.looksLikePhoneNumber(value)
                  ? SingleLinePhoneText(
                      value,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textDark,
                      ),
                    )
                  : Text(
                      value,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textDark,
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConfirmedBookingBanner(Map<String, String> booking) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _successGreen.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _successGreen.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.check_circle_rounded, color: _successGreen, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_tr('appointment_confirmed_title', 'Appointment Confirmed'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: _successGreen,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Booked with ${booking['doctorName']} on ${booking['date']} at ${booking['timeSlot']} (${booking['treatment']}).',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppointmentAvailabilitySection(DoctorModel doc) {
    final avail = _currentAvailability;
    final allSlots = avail?.allSlots ?? const <String>[];
    final availableSlots = BookingRulesConfig.filterBookableSlotsForDate(
      _selectedDate,
      avail?.availableSlots ?? const <String>[],
    );
    final isBlocked = avail?.isBlocked ?? false;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Section Header + Custom Date Picker Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(Icons.event_available_rounded, size: 20, color: AppTheme.primaryBlue),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(_tr('appointment_availability', 'Appointment Availability'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textDark,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: _pickCustomDate,
                icon: const Icon(Icons.calendar_month_rounded, size: 16),
                label: Text(_tr('pick_date', 'Pick Date'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.primaryBlue,
                  side: BorderSide(color: AppTheme.primaryBlue.withValues(alpha: 0.35)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(_tr('select_date_slot_sub', 'Select an available date and time slot to book your appointment.'),
            style: const TextStyle(fontSize: 12.5, color: AppTheme.textMedium),
          ),
          const SizedBox(height: 16),

          // Step 1: Select Available Date
          Text(_tr('select_available_date', 'Select Available Date'),
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppTheme.textDark,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _availableDates.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final date = _availableDates[index];
                final dateStr = _formatDateIso(date);
                final isSelected = date.year == _selectedDate.year &&
                    date.month == _selectedDate.month &&
                    date.day == _selectedDate.day;
                final configured = _configuredDateMap[dateStr];
                final isDateBlocked = configured?.isBlocked == true;

                return GestureDetector(
                  key: Key('date_chip_$dateStr'),
                  onTap: () {
                    setState(() => _selectedDate = date);
                    _loadAvailabilityForDate(date);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 68,
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AppTheme.primaryBlue
                          : (isDateBlocked ? const Color(0x14FE3434) : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isSelected
                            ? AppTheme.primaryBlue
                            : (isDateBlocked ? const Color(0x40FE3434) : Colors.grey.shade300),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _weekdayNames[date.weekday - 1],
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isSelected
                                ? Colors.white.withValues(alpha: 0.85)
                                : (isDateBlocked ? AppTheme.statusCancelText : AppTheme.textMedium),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${date.day}',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isSelected
                                ? Colors.white
                                : (isDateBlocked ? AppTheme.statusCancelText : AppTheme.textDark),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isDateBlocked ? 'Blocked' : _monthNames[date.month - 1],
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: isSelected
                                ? Colors.white.withValues(alpha: 0.9)
                                : (isDateBlocked ? AppTheme.statusCancelText : AppTheme.primaryBlue),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          const SizedBox(height: 20),

          // Step 2: Time Slots Header & Legend
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Available Time Slots (${_formatReadableDate(_selectedDate)})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!_isLoadingSlots && !isBlocked)
                Text(
                  '${availableSlots.length} available',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: _successGreen,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              _buildLegendIndicator(
                color: Colors.white,
                borderColor: AppTheme.primaryBlue.withValues(alpha: 0.4),
                label: 'Available',
              ),
              _buildLegendIndicator(
                color: AppTheme.primaryBlue,
                borderColor: AppTheme.primaryBlue,
                label: 'Selected',
              ),
              _buildLegendIndicator(
                color: Colors.grey.shade200,
                borderColor: Colors.grey.shade300,
                label: 'Booked',
              ),
              _buildLegendIndicator(
                color: const Color(0x14FE3434),
                borderColor: const Color(0x40FE3434),
                label: 'Unavailable',
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Time Slots Grid / States
          if (_isLoadingSlots)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (isBlocked)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_rounded, color: Color(0xFFFE3434), size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Unavailable on ${_formatReadableDate(_selectedDate)}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFE3434),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          avail?.blockedReason?.isNotEmpty == true
                              ? avail!.blockedReason!
                              : 'Doctor is unavailable on this date. Please select another date.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFFFE3434),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else if (avail != null && !avail.isWorkingDay)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_rounded, color: Color(0xFFFE3434), size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Doctor does not consult on ${avail.dayOfWeek.isNotEmpty ? '${avail.dayOfWeek}s' : 'this day'}. Please select a configured working day.',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textDark,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (allSlots.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.schedule_rounded, color: Color(0xFFFE3434), size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_tr('no_slots_available', 'No appointment slots configured for this date. Please choose another date.'),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textDark,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (availableSlots.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0x40FE3434)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event_busy_rounded, color: Color(0xFFFE3434), size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_tr('all_slots_fully_booked', 'All Slots Fully Booked'),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textDark,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(_tr('all_slots_booked_sub', 'All published slots for this date have been booked. Please pick another date.'),
                          style: const TextStyle(fontSize: 11.5, color: Colors.black54),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: availableSlots.map((slot) {
                final isSlotSelected = _selectedTimeSlot == slot;

                return InkWell(
                  key: Key('time_slot_$slot'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    setState(() {
                      _selectedTimeSlot = slot;
                    });
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isSlotSelected ? AppTheme.primaryBlue : Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSlotSelected
                            ? AppTheme.primaryBlue
                            : AppTheme.primaryBlue.withValues(alpha: 0.35),
                        width: isSlotSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isSlotSelected ? Icons.check_circle_rounded : Icons.access_time_rounded,
                          size: 15,
                          color: isSlotSelected ? Colors.white : AppTheme.primaryBlue,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            slot,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isSlotSelected ? Colors.white : AppTheme.textDark,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),

          if (!widget.isAdminView && !widget.isClinicView && !widget.isDoctorView) ...[
            const SizedBox(height: 20),

            // Consultation Type Selector (Online vs In-Person)
            Text(_tr('consultation_mode', 'Consultation Mode'),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    key: const Key('profile_booking_mode_in_person'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      if (_selectedConsultationMode != 'In-Person') {
                        setState(() {
                          _selectedConsultationMode = 'In-Person';
                          _selectedTimeSlot = null;
                        });
                        _loadAvailabilityForDate(_selectedDate);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                      decoration: BoxDecoration(
                        color: _selectedConsultationMode == 'In-Person'
                            ? AppTheme.primaryBlue
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _selectedConsultationMode == 'In-Person'
                              ? AppTheme.primaryBlue
                              : Colors.grey.shade300,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.local_hospital_outlined,
                            size: 16,
                            color: _selectedConsultationMode == 'In-Person' ? Colors.white : AppTheme.primaryBlue,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(_tr('in_person', 'In-Person'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _selectedConsultationMode == 'In-Person' ? Colors.white : AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: InkWell(
                    key: const Key('profile_booking_mode_online'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      if (_selectedConsultationMode != 'Online') {
                        setState(() {
                          _selectedConsultationMode = 'Online';
                          _selectedTimeSlot = null;
                        });
                        _loadAvailabilityForDate(_selectedDate);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                      decoration: BoxDecoration(
                        color: _selectedConsultationMode == 'Online'
                            ? AppTheme.primaryBlue
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _selectedConsultationMode == 'Online'
                              ? AppTheme.primaryBlue
                              : Colors.grey.shade300,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.videocam_outlined,
                            size: 16,
                            color: _selectedConsultationMode == 'Online' ? Colors.white : AppTheme.primaryBlue,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(_tr('online', 'Online'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: _selectedConsultationMode == 'Online' ? Colors.white : AppTheme.textDark,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Step 3: Consultation Reason & Notes (Patient only)
            Text(_tr('consultation_reason', 'Consultation Reason'),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppTheme.textDark,
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _selectedTreatment,
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
              ),
              items: _treatmentOptions
                  .map(
                    (item) => DropdownMenuItem<String>(
                      value: item,
                      child: Text(
                        item,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) {
                  setState(() => _selectedTreatment = val);
                }
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _symptomsController,
              maxLines: 2,
              decoration: InputDecoration(
                hintText: _tr('consultation_reason_hint', 'Optional: Describe symptoms or notes for the doctor...'),
                hintStyle: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
                filled: true,
                fillColor: const Color(0xFFF8FAFC),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
              ),
            ),

            const SizedBox(height: 20),

            // Book Appointment Action Button (Patient only)
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton.icon(
                key: const Key('book_appointment_button'),
                onPressed: (_isBooking || isBlocked || _selectedTimeSlot == null)
                    ? null
                    : _handleBookAppointment,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.grey.shade300,
                  disabledForegroundColor: Colors.grey.shade600,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  elevation: 0,
                ),
                icon: _isBooking
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.calendar_today_rounded, size: 18),
                label: Text(
                  _isBooking
                      ? _tr('confirming_booking', 'Booking Appointment...')
                      : (_selectedTimeSlot != null
                          ? '${_tr('book_appointment', 'Book Appointment')} (${_isPatientMode ? PatientLocaleService().formatTimeSlot(_selectedTimeSlot!) : _selectedTimeSlot})'
                          : _tr('book_appointment', 'Book Appointment')),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLegendIndicator({
    required Color color,
    required Color borderColor,
    required String label,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: borderColor),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textMedium,
          ),
        ),
      ],
    );
  }
}

