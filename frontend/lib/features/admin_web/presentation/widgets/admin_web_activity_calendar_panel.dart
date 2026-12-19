import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../admin/presentation/screens/patient_details_screen.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart'
    as public_profile;
import '../../admin_web_session_guard.dart';

/// GS HEALTH — Admin Web Portal Compact Activity Calendar (Daily Quick Review)
///
/// Strictly isolated to the Admin Web Portal (`AdminWebPortalScope`).
/// Never mounted in the mobile application (`main.dart`).
///
/// Preserves the exact calendar API calls, month navigation, date selection,
/// activity count calculations, filters, and drill-down workflows of
/// `AdminActivityCalendarPanel`, while presenting a compact centered monthly
/// calendar (`maxWidth: 680`, fixed `48px` day cells) with the Daily Quick
/// Review KPI grid and readable enterprise tables directly below.
class AdminWebActivityCalendarPanel extends StatefulWidget {
  final PatientProblemService problemService;
  final String? initialDateYmd;

  const AdminWebActivityCalendarPanel({
    super.key,
    required this.problemService,
    this.initialDateYmd,
  });

  @override
  State<AdminWebActivityCalendarPanel> createState() =>
      _AdminWebActivityCalendarPanelState();
}

class _AdminWebActivityCalendarPanelState
    extends State<AdminWebActivityCalendarPanel> {
  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static const List<String> _weekdays = [
    'Sun',
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
  ];

  static const List<String> _statusOptions = [
    'All',
    'Pending',
    'Confirmed',
    'Completed',
    'Cancelled',
    'Accepted',
    'Rejected',
  ];

  late DateTime _visibleMonth;
  late String _selectedDate;
  String _todayYmd = '';

  bool _isLoadingMonth = true;
  bool _isLoadingDay = false;
  bool _isSessionExpiredError = false;
  String? _errorMessage;

  Map<String, Map<String, dynamic>> _daysMap = {};
  Map<String, dynamic> _monthlyTotals = {};
  Map<String, dynamic>? _dayDetail;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'All';
  int _activeSectionTab = 0;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _todayYmd = _formatYmd(now);
    if (widget.initialDateYmd != null &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(widget.initialDateYmd!)) {
      _selectedDate = widget.initialDateYmd!;
      final parsed = DateTime.tryParse(_selectedDate) ?? now;
      _visibleMonth = DateTime(parsed.year, parsed.month, 1);
    } else {
      _selectedDate = _todayYmd;
      _visibleMonth = DateTime(now.year, now.month, 1);
    }
    _loadMonthAndDay();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatYmd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String _formatYm(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    return '$y-$m';
  }

  String _formatFriendlyDate(String ymd) {
    final dt = DateTime.tryParse(ymd);
    if (dt == null) return ymd;
    return '${dt.day} ${_monthNames[dt.month - 1]} ${dt.year}';
  }

  Future<void> _loadMonthAndDay() async {
    setState(() {
      _isLoadingMonth = true;
      _isSessionExpiredError = false;
      _errorMessage = null;
    });
    final res = await AdminWebSessionGuard().executeAuthenticatedCall(
      () => ApiService().fetchAdminActivityCalendarMonth(
        month: _formatYm(_visibleMonth),
        date: _selectedDate,
        search: _searchQuery,
        status: _statusFilter,
        includeDay: true,
      ),
    );
    if (!mounted) return;
    if (res['success'] == true) {
      final rawDays = res['days'];
      final parsedDays = <String, Map<String, dynamic>>{};
      if (rawDays is Map) {
        rawDays.forEach((k, v) {
          if (v is Map) {
            parsedDays[k.toString()] = Map<String, dynamic>.from(v);
          }
        });
      }
      setState(() {
        _todayYmd = (res['today'] ?? _todayYmd).toString();
        _daysMap = parsedDays;
        _monthlyTotals = res['monthlyTotals'] is Map
            ? Map<String, dynamic>.from(res['monthlyTotals'] as Map)
            : {};
        _dayDetail = res['dayDetail'] is Map
            ? Map<String, dynamic>.from(res['dayDetail'] as Map)
            : null;
        _isLoadingMonth = false;
        _isSessionExpiredError = false;
        _errorMessage = null;
      });
    } else {
      final expired = res['sessionExpired'] == true ||
          AdminWebSessionGuard.isTokenAuthFailure(res);
      setState(() {
        _isLoadingMonth = false;
        _isSessionExpiredError = expired;
        _errorMessage =
            (res['message'] ?? 'Unable to load Activity Calendar.').toString();
      });
    }
  }

  Future<void> _loadSelectedDayOnly() async {
    setState(() {
      _isLoadingDay = true;
      _isSessionExpiredError = false;
      _errorMessage = null;
    });
    final res = await AdminWebSessionGuard().executeAuthenticatedCall(
      () => ApiService().fetchAdminActivityCalendarDay(
        date: _selectedDate,
        search: _searchQuery,
        status: _statusFilter,
      ),
    );
    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _dayDetail = res;
        _isLoadingDay = false;
        _isSessionExpiredError = false;
      });
    } else {
      final expired = res['sessionExpired'] == true ||
          AdminWebSessionGuard.isTokenAuthFailure(res);
      setState(() {
        _isLoadingDay = false;
        _isSessionExpiredError = expired;
        _errorMessage =
            (res['message'] ?? 'Unable to load daily summary.').toString();
      });
    }
  }

  void _changeMonth(int delta) {
    final nextMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month + delta, 1);
    final newSelected = _formatYmd(nextMonth);
    setState(() {
      _visibleMonth = nextMonth;
      _selectedDate = newSelected;
    });
    _loadMonthAndDay();
  }

  void _jumpToToday() {
    final todayDt = DateTime.tryParse(_todayYmd) ?? DateTime.now();
    setState(() {
      _visibleMonth = DateTime(todayDt.year, todayDt.month, 1);
      _selectedDate = _formatYmd(todayDt);
    });
    _loadMonthAndDay();
  }

  void _selectDate(String ymd) {
    if (_selectedDate == ymd && _dayDetail != null) return;
    setState(() => _selectedDate = ymd);
    _loadSelectedDayOnly();
  }

  void _openPatientDetails({
    required String patientId,
    required String patientName,
    String patientPhone = '',
    String city = '',
  }) {
    final cleanId = patientId.trim();
    PatientProfile? matched;
    for (final p in widget.problemService.allPatients) {
      if (cleanId.isNotEmpty && p.id.trim() == cleanId) {
        matched = p;
        break;
      }
      if (patientPhone.trim().isNotEmpty &&
          p.phone.trim() == patientPhone.trim()) {
        matched = p;
        break;
      }
    }
    final target = matched ??
        PatientProfile(
          id: cleanId,
          name: patientName.trim().isNotEmpty ? patientName.trim() : 'Patient',
          phone: patientPhone.trim(),
          city: city.trim(),
        );
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PatientDetailsScreen(patient: target)),
    );
  }

  void _openDoctorDetails(Map<String, dynamic> docItem) {
    final docId = (docItem['doctorId'] ?? '').toString().trim();
    final docUserId = (docItem['userId'] ?? '').toString().trim();
    DoctorModel? matched;
    for (final d in widget.problemService.allDoctors) {
      if ((docId.isNotEmpty && d.id.trim() == docId) ||
          (docUserId.isNotEmpty && d.userId.trim() == docUserId)) {
        matched = d;
        break;
      }
    }
    if (matched != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => public_profile.DoctorProfileScreen(doctor: matched!),
        ),
      );
      return;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.medical_services_rounded,
                        color: AppTheme.gsNavy, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        (docItem['name'] ?? 'Doctor').toString(),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
                const Divider(),
                if ((docItem['specialty'] ?? '').toString().isNotEmpty)
                  _metaRow('Specialty', docItem['specialty'].toString()),
                if ((docItem['qualification'] ?? '').toString().isNotEmpty)
                  _metaRow(
                      'Qualifications', docItem['qualification'].toString()),
                if ((docItem['clinicName'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic', docItem['clinicName'].toString()),
                if ((docItem['clinicPhone'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic Contact', docItem['clinicPhone'].toString(),
                      isPhone: true),
                _metaRow('Referrals Received',
                    '${docItem['referralsReceivedCount'] ?? 0}'),
                _metaRow(
                  'Appointments',
                  '${docItem['appointmentsCount'] ?? 0} (${docItem['completedVisitsCount'] ?? 0} Completed Visits)',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openAppointmentSheet(Map<String, dynamic> appt) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.event_note_rounded,
                        color: AppTheme.gsNavy, size: 20),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Appointment & Visit Details',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
                const Divider(),
                _metaRow('Appointment ID', (appt['id'] ?? '').toString()),
                _metaRow('Patient', (appt['patientName'] ?? '').toString()),
                if ((appt['patientPhone'] ?? '').toString().isNotEmpty)
                  _metaRow('Patient Phone', appt['patientPhone'].toString(),
                      isPhone: true),
                _metaRow('Doctor', (appt['doctorName'] ?? '').toString()),
                if ((appt['clinicName'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic', appt['clinicName'].toString()),
                _metaRow('Date & Time',
                    '${appt['date'] ?? ''} • ${appt['timeSlot'] ?? 'TBD'}'),
                _metaRow('Consultation Mode',
                    (appt['consultationType'] ?? 'In-Person').toString()),
                _metaRow('Appointment Status', (appt['status'] ?? '').toString()),
                _metaRow('Visit Status', (appt['visitStatus'] ?? '').toString()),
                if ((appt['treatment'] ?? '').toString().isNotEmpty)
                  _metaRow('Treatment / Reason', appt['treatment'].toString()),
                const SizedBox(height: 12),
                if ((appt['patientId'] ?? '').toString().isNotEmpty)
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openPatientDetails(
                          patientId: appt['patientId'].toString(),
                          patientName: (appt['patientName'] ?? '').toString(),
                          patientPhone: (appt['patientPhone'] ?? '').toString(),
                        );
                      },
                      icon: const Icon(Icons.person_search_rounded, size: 16),
                      label: const Text('Open Patient Tracking Profile'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value, {bool isPhone = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 136,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textMuted,
              ),
            ),
          ),
          Expanded(
            child: isPhone
                ? SingleLinePhoneText(
                    value,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textDark,
                    ),
                  )
                : Text(
                    value,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textDark,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final summary = _dayDetail?['summary'] is Map
        ? Map<String, dynamic>.from(_dayDetail!['summary'] as Map)
        : <String, dynamic>{};

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_errorMessage != null) _buildErrorBanner(_errorMessage!),

          // 1. Compact Centered Monthly Calendar Container
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: _buildCompactCalendarCard(),
            ),
          ),
          const SizedBox(height: 16),

          // 2. Daily Quick Review directly below the Calendar
          _buildDailyQuickReviewCard(summary),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String msg) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: AppTheme.gsRed, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFF991B1B),
                fontWeight: FontWeight.w600,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_isSessionExpiredError)
            ElevatedButton(
              key: const Key('admin_web_cal_relogin_btn'),
              onPressed: () {
                final router = GoRouter.maybeOf(context);
                router?.go('/login?expired=1');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Sign In Again',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            )
          else
            TextButton(
              onPressed: _loadMonthAndDay,
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Retry',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCompactCalendarCard() {
    final firstDayOfMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final daysInMonth =
        DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0).day;
    final leadingBlanks = firstDayOfMonth.weekday % 7; // Sunday = 0
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;

    return Container(
      key: const Key('admin_web_activity_calendar_card'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0A244D).withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Compact Month Navigation + Today Shortcut
          Row(
            children: [
              _navIconButton(
                key: const Key('admin_activity_cal_prev_month'),
                tooltip: 'Previous Month',
                icon: Icons.chevron_left_rounded,
                onPressed: () => _changeMonth(-1),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.calendar_month_rounded,
                      size: 16,
                      color: AppTheme.gsNavy,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${_monthNames[_visibleMonth.month - 1]} ${_visibleMonth.year}',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.gsNavy,
                          letterSpacing: -0.2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const Key('admin_activity_cal_today_btn'),
                onPressed: _jumpToToday,
                icon: const Icon(Icons.today_rounded, size: 13),
                label: const Text(
                  'Today',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.gsNavy,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _navIconButton(
                key: const Key('admin_activity_cal_next_month'),
                tooltip: 'Next Month',
                icon: Icons.chevron_right_rounded,
                onPressed: () => _changeMonth(1),
              ),
              const SizedBox(width: 4),
              _navIconButton(
                key: const Key('admin_activity_cal_refresh_btn'),
                tooltip: 'Refresh Activity Calendar',
                icon: Icons.refresh_rounded,
                onPressed: _loadMonthAndDay,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Compact Horizontal Monthly Activity Summary Strip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              runSpacing: 6,
              children: [
                _monthlyMetricChip(
                  'Active Days',
                  '${_monthlyTotals['activeDays'] ?? 0}',
                  AppTheme.gsNavy,
                ),
                _monthlyMetricChip(
                  'Referrals',
                  '${_monthlyTotals['referrals'] ?? 0}',
                  const Color(0xFF2563EB),
                ),
                _monthlyMetricChip(
                  'Appts',
                  '${_monthlyTotals['appointments'] ?? 0}',
                  const Color(0xFF059669),
                ),
                _monthlyMetricChip(
                  'Visits',
                  '${_monthlyTotals['completedVisits'] ?? 0}',
                  const Color(0xFF0D9488),
                ),
                _monthlyMetricChip(
                  'Reg',
                  '${_monthlyTotals['registrations'] ?? 0}',
                  const Color(0xFF7C3AED),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // 7 Evenly Sized Weekday Headers
          Row(
            children: _weekdays
                .map(
                  (w) => Expanded(
                    child: Center(
                      child: Text(
                        w,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 6),

          // Compact Fixed-Height Day Cell Grid (never stretches vertically)
          if (_isLoadingMonth)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 42),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            )
          else
            GridView.builder(
              key: const Key('admin_web_activity_calendar_grid'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: totalCells,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 5,
                crossAxisSpacing: 5,
                mainAxisExtent: 48,
              ),
              itemBuilder: (context, index) {
                final dayNum = index - leadingBlanks + 1;
                if (dayNum < 1 || dayNum > daysInMonth) {
                  return Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFFAFBFD),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  );
                }

                final ymd = _formatYmd(
                    DateTime(_visibleMonth.year, _visibleMonth.month, dayNum));
                final info = _daysMap[ymd];
                final hasActivity = info != null && info['hasActivity'] == true;
                final totalCount =
                    (info?['totalActivities'] as num?)?.toInt() ?? 0;
                final hasRefs =
                    ((info?['referralsCount'] as num?)?.toInt() ?? 0) > 0;
                final hasAppts =
                    ((info?['appointmentsCount'] as num?)?.toInt() ?? 0) > 0;
                final hasVisits =
                    ((info?['completedVisitsCount'] as num?)?.toInt() ?? 0) > 0;
                final hasReg = (((info?['patientRegistrationsCount'] as num?)
                                ?.toInt() ??
                            0) +
                        ((info?['doctorRegistrationsCount'] as num?)?.toInt() ??
                            0) +
                        ((info?['clinicRegistrationsCount'] as num?)?.toInt() ??
                            0)) >
                    0;

                final isSelected = ymd == _selectedDate;
                final isToday = ymd == _todayYmd;

                final Color fillColor = isSelected
                    ? AppTheme.gsNavy
                    : (isToday
                        ? const Color(0xFFFFF5F5)
                        : (hasActivity
                            ? const Color(0xFFEFF6FF)
                            : Colors.white));

                final Color borderColor = isSelected
                    ? AppTheme.gsNavy
                    : (isToday
                        ? AppTheme.gsRed
                        : (hasActivity
                            ? const Color(0xFF93C5FD)
                            : const Color(0xFFE2E8F0)));

                return Material(
                  color: fillColor,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    key: Key('admin_activity_cal_day_$ymd'),
                    onTap: () => _selectDate(ymd),
                    borderRadius: BorderRadius.circular(8),
                    hoverColor: isSelected
                        ? AppTheme.gsNavy
                        : AppTheme.gsNavy.withValues(alpha: 0.06),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: borderColor,
                          width: isSelected || isToday ? 1.5 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '$dayNum',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.0,
                                  fontWeight: isSelected || isToday || hasActivity
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? Colors.white
                                      : (isToday
                                          ? AppTheme.gsRed
                                          : AppTheme.textDark),
                                ),
                              ),
                              if (totalCount > 0)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? Colors.white.withValues(alpha: 0.2)
                                        : AppTheme.gsNavy.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '$totalCount',
                                    style: TextStyle(
                                      fontSize: 9,
                                      height: 1.0,
                                      fontWeight: FontWeight.w800,
                                      color: isSelected
                                          ? Colors.white
                                          : AppTheme.gsNavy,
                                    ),
                                  ),
                                )
                              else if (isToday)
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? const Color(0xFFFCA5A5)
                                        : AppTheme.gsRed,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                            ],
                          ),
                          if (hasActivity)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                if (hasRefs)
                                  _dot(isSelected
                                      ? Colors.white
                                      : const Color(0xFF2563EB)),
                                if (hasAppts)
                                  _dot(isSelected
                                      ? const Color(0xFF86EFAC)
                                      : const Color(0xFF059669)),
                                if (hasVisits)
                                  _dot(isSelected
                                      ? const Color(0xFF99F6E4)
                                      : const Color(0xFF0D9488)),
                                if (hasReg)
                                  _dot(isSelected
                                      ? const Color(0xFFD8B4FE)
                                      : const Color(0xFF7C3AED)),
                                if (!hasRefs &&
                                    !hasAppts &&
                                    !hasVisits &&
                                    !hasReg)
                                  _dot(isSelected
                                      ? Colors.white70
                                      : const Color(0xFFF59E0B)),
                              ],
                            )
                          else
                            const SizedBox(height: 5),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 10),

          // Compact Legend Strip
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.center,
            children: [
              _legendChipSwatch(AppTheme.gsNavy, 'Selected', solid: true),
              _legendChipSwatch(AppTheme.gsRed, 'Today', solid: false),
              _legendDotLabel(const Color(0xFF2563EB), 'Referrals'),
              _legendDotLabel(const Color(0xFF059669), 'Appointments'),
              _legendDotLabel(const Color(0xFF0D9488), 'Visits'),
              _legendDotLabel(const Color(0xFF7C3AED), 'Registrations'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _navIconButton({
    Key? key,
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: key,
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Icon(icon, size: 18, color: AppTheme.gsNavy),
        ),
      ),
    );
  }

  Widget _monthlyMetricChip(String label, String value, Color accent) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          '$label:',
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF475569),
          ),
        ),
        const SizedBox(width: 3),
        Text(
          value,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: accent,
          ),
        ),
      ],
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: 5,
      height: 5,
      margin: const EdgeInsets.only(right: 3),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  Widget _legendDotLabel(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: Color(0xFF64748B),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _legendChipSwatch(Color color, String label, {required bool solid}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: solid ? color : color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(3),
            border: Border.all(color: color, width: 1.2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: Color(0xFF64748B),
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildDailyQuickReviewCard(Map<String, dynamic> summary) {
    final referrals = _asMapList(_dayDetail?['referrals']);
    final patientsObj = _dayDetail?['patients'] is Map
        ? Map<String, dynamic>.from(_dayDetail!['patients'] as Map)
        : <String, dynamic>{};
    final patientItems = _asMapList(patientsObj['items']);
    final doctors = _asMapList(_dayDetail?['doctors']);
    final apptsObj = _dayDetail?['appointmentsAndVisits'] is Map
        ? Map<String, dynamic>.from(_dayDetail!['appointmentsAndVisits'] as Map)
        : <String, dynamic>{};
    final apptTotals = apptsObj['totals'] is Map
        ? Map<String, dynamic>.from(apptsObj['totals'] as Map)
        : <String, dynamic>{};
    final appointments = _asMapList(apptsObj['items']);
    final otherActivities = _asMapList(_dayDetail?['otherActivities']);

    final totalEvents = (summary['totalActivities'] as num?)?.toInt() ??
        (referrals.length + appointments.length + otherActivities.length);

    final kpiItems = <_DailyKpi>[
      _DailyKpi('Referrals', '${summary['referralsTotal'] ?? referrals.length}',
          const Color(0xFF2563EB), Icons.group_add_rounded),
      _DailyKpi('Patients Reg.', '${summary['patientsRegistered'] ?? 0}',
          const Color(0xFF7C3AED), Icons.person_add_alt_1_rounded),
      _DailyKpi('Doctors Active', '${summary['doctorsActiveCount'] ?? doctors.length}',
          const Color(0xFF0369A1), Icons.medical_services_rounded),
      _DailyKpi('Appts Scheduled', '${apptTotals['scheduled'] ?? appointments.length}',
          AppTheme.gsNavy, Icons.calendar_today_rounded),
      _DailyKpi('Completed Visits', '${apptTotals['completedVisits'] ?? 0}',
          const Color(0xFF059669), Icons.verified_rounded),
      _DailyKpi('Pending Appts', '${apptTotals['pending'] ?? 0}',
          const Color(0xFFD97706), Icons.schedule_rounded),
      _DailyKpi('Cancelled', '${apptTotals['cancelled'] ?? 0}', AppTheme.gsRed,
          Icons.cancel_outlined),
      _DailyKpi(
          'Other Events',
          '${summary['otherActivitiesCount'] ?? otherActivities.length}',
          const Color(0xFF475569),
          Icons.history_rounded),
    ];

    return Container(
      key: const Key('admin_activity_cal_daily_panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0A244D).withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Daily Summary Header
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.summarize_rounded,
                    color: AppTheme.gsNavy, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily Quick Review — ${_formatFriendlyDate(_selectedDate)}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Text(
                      'Referrals, scheduled appointments, and completed visits tracked separately from database timestamps.',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$totalEvents events',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Compact Responsive Daily KPI Grid
          LayoutBuilder(
            builder: (context, constraints) {
              final int cols = constraints.maxWidth >= 820
                  ? 4
                  : (constraints.maxWidth >= 520 ? 3 : 2);
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: kpiItems.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  mainAxisExtent: 64,
                ),
                itemBuilder: (_, idx) => _buildCompactKpiCard(kpiItems[idx]),
              );
            },
          ),
          const SizedBox(height: 14),

          // Search + Status Filter Toolbar
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: TextField(
                  key: const Key('admin_activity_cal_search_input'),
                  controller: _searchController,
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search patient, doctor, referral ID...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 15),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                              _loadSelectedDayOnly();
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 9),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onSubmitted: (val) {
                    setState(() => _searchQuery = val.trim());
                    _loadSelectedDayOnly();
                  },
                ),
              ),
              SizedBox(
                width: 164,
                child: DropdownButtonFormField<String>(
                  key: const Key('admin_activity_cal_status_filter'),
                  initialValue: _statusFilter,
                  isDense: true,
                  decoration: InputDecoration(
                    labelText: 'Status',
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 8),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  items: _statusOptions
                      .map(
                        (s) => DropdownMenuItem(
                          value: s,
                          child: Text(s, style: const TextStyle(fontSize: 12)),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val == null) return;
                    setState(() => _statusFilter = val);
                    _loadSelectedDayOnly();
                  },
                ),
              ),
              ElevatedButton.icon(
                key: const Key('admin_activity_cal_apply_filter_btn'),
                onPressed: () {
                  setState(() => _searchQuery = _searchController.text.trim());
                  _loadSelectedDayOnly();
                },
                icon: const Icon(Icons.filter_list_rounded, size: 15),
                label: const Text(
                  'Apply',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Section Filter Tabs
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _sectionChip(0, 'All Sections'),
                _sectionChip(1, 'Referrals (${referrals.length})'),
                _sectionChip(2, 'Patients (${patientItems.length})'),
                _sectionChip(3, 'Doctors (${doctors.length})'),
                _sectionChip(
                    4, 'Appointments & Visits (${appointments.length})'),
                _sectionChip(
                    5, 'Other Activities (${otherActivities.length})'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (_isLoadingDay)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            )
          else if (totalEvents == 0 && patientItems.isEmpty && doctors.isEmpty)
            _buildEmptyDayState()
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_activeSectionTab == 0 || _activeSectionTab == 1)
                  _buildReferralsTable(referrals),
                if (_activeSectionTab == 0 || _activeSectionTab == 2)
                  _buildPatientsTable(patientItems),
                if (_activeSectionTab == 0 || _activeSectionTab == 3)
                  _buildDoctorsTable(doctors),
                if (_activeSectionTab == 0 || _activeSectionTab == 4)
                  _buildAppointmentsTable(appointments),
                if (_activeSectionTab == 0 || _activeSectionTab == 5)
                  _buildOtherActivitiesTable(otherActivities),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildCompactKpiCard(_DailyKpi item) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFBFD),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: item.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(item.icon, size: 15, color: item.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  item.value,
                  style: TextStyle(
                    fontSize: 17,
                    height: 1.0,
                    fontWeight: FontWeight.w800,
                    color: item.accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionChip(int idx, String label) {
    final active = _activeSectionTab == idx;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        key: Key('admin_activity_cal_tab_$idx'),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AppTheme.gsNavy,
          ),
        ),
        selected: active,
        selectedColor: AppTheme.gsNavy,
        backgroundColor: const Color(0xFFF1F5F9),
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _activeSectionTab = idx),
      ),
    );
  }

  Widget _buildEmptyDayState() {
    return Container(
      key: const Key('admin_activity_cal_empty_state'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 20),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          const Icon(Icons.event_busy_rounded,
              size: 32, color: Color(0xFF94A3B8)),
          const SizedBox(height: 8),
          Text(
            'No activity recorded on ${_formatFriendlyDate(_selectedDate)}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.gsNavy,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Select a highlighted date on the calendar above to review referrals, appointments, visits, and registrations.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeading(String title, int count, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppTheme.gsNavy),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: AppTheme.gsNavy,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$count',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppTheme.gsNavy,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tableShell(Widget table) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: table,
        ),
      ),
    );
  }

  Widget _buildReferralsTable(List<Map<String, dynamic>> referrals) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading(
            'A. Referral Overview', referrals.length, Icons.group_add_rounded),
        if (referrals.isEmpty)
          _emptyInline('No referrals recorded on this date.')
        else
          _tableShell(
            DataTable(
              headingRowHeight: 38,
              dataRowMinHeight: 42,
              dataRowMaxHeight: 52,
              columnSpacing: 20,
              headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              columns: const [
                DataColumn(label: Text('Referral / Patient', style: _thStyle)),
                DataColumn(label: Text('Referred By', style: _thStyle)),
                DataColumn(label: Text('Assigned Doctor', style: _thStyle)),
                DataColumn(label: Text('Status', style: _thStyle)),
                DataColumn(label: Text('Created', style: _thStyle)),
                DataColumn(label: Text('Action', style: _thStyle)),
              ],
              rows: referrals.map((r) {
                final status = (r['status'] ?? 'Pending').toString();
                return DataRow(
                  cells: [
                    DataCell(
                      Column(
                        key: Key('cal_referral_${r['id']}'),
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (r['patientName'] ?? 'Patient').toString(),
                            style: _tdBoldStyle,
                          ),
                          Text(
                            (r['referralCode'] ?? r['id'] ?? '').toString(),
                            style: _tdMutedStyle,
                          ),
                        ],
                      ),
                    ),
                    DataCell(Text(
                      '${r['referredByName'] ?? 'User'}${(r['referredByRole'] ?? '').toString().isNotEmpty ? ' (${r['referredByRole']})' : ''}',
                      style: _tdStyle,
                    )),
                    DataCell(Text(
                      '${r['assignedDoctorName'] ?? 'Unassigned'}${(r['clinicName'] ?? '').toString().isNotEmpty ? ' • ${r['clinicName']}' : ''}',
                      style: _tdStyle,
                    )),
                    DataCell(_statusPill(status, _statusColor(status))),
                    DataCell(Text(
                      (r['createdDateTime'] ??
                              r['createdTime'] ??
                              _selectedDate)
                          .toString(),
                      style: _tdMutedStyle,
                    )),
                    DataCell(
                      TextButton(
                        onPressed: () => _openPatientDetails(
                          patientId: (r['patientId'] ?? '').toString(),
                          patientName:
                              (r['patientName'] ?? 'Patient').toString(),
                          patientPhone: (r['patientPhone'] ?? '').toString(),
                        ),
                        child: const Text('View Patient',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildPatientsTable(List<Map<String, dynamic>> patients) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading('B. Patient Overview', patients.length,
            Icons.people_outline_rounded),
        if (patients.isEmpty)
          _emptyInline(
              'No patient registrations, referrals, or visits on this date.')
        else
          _tableShell(
            DataTable(
              headingRowHeight: 38,
              dataRowMinHeight: 42,
              dataRowMaxHeight: 52,
              columnSpacing: 20,
              headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              columns: const [
                DataColumn(label: Text('Patient', style: _thStyle)),
                DataColumn(label: Text('Phone', style: _thStyle)),
                DataColumn(label: Text('Activity Counts', style: _thStyle)),
                DataColumn(label: Text('Status', style: _thStyle)),
                DataColumn(label: Text('Action', style: _thStyle)),
              ],
              rows: patients.map((p) {
                final reg = p['registeredOnDate'] == true;
                final refs = (p['referralsCount'] as num?)?.toInt() ?? 0;
                final appts = (p['appointmentsCount'] as num?)?.toInt() ?? 0;
                final visits =
                    (p['completedVisitsCount'] as num?)?.toInt() ?? 0;
                final visitStatus =
                    (p['latestVisitStatus'] ?? 'No Visit Recorded').toString();
                final badgeText = visits > 0
                    ? 'Completed Visit'
                    : (reg ? 'Registered' : visitStatus);
                final badgeColor = visits > 0
                    ? const Color(0xFF059669)
                    : (reg ? const Color(0xFF7C3AED) : AppTheme.gsNavy);

                return DataRow(
                  cells: [
                    DataCell(
                      Text(
                        (p['name'] ?? 'Patient').toString(),
                        key: Key('cal_patient_${p['patientId'] ?? p['name']}'),
                        style: _tdBoldStyle,
                      ),
                    ),
                    DataCell(
                      (p['phone'] ?? '').toString().trim().isNotEmpty
                          ? SingleLinePhoneText(
                              p['phone'].toString().trim(),
                              style: _tdStyle,
                            )
                          : const Text('—', style: _tdMutedStyle),
                    ),
                    DataCell(Text(
                      'Refs: $refs  •  Appts: $appts  •  Visits: $visits',
                      style: _tdStyle,
                    )),
                    DataCell(_statusPill(badgeText, badgeColor)),
                    DataCell(
                      TextButton(
                        onPressed: () => _openPatientDetails(
                          patientId: (p['patientId'] ?? '').toString(),
                          patientName: (p['name'] ?? 'Patient').toString(),
                          patientPhone: (p['phone'] ?? '').toString(),
                          city: (p['city'] ?? '').toString(),
                        ),
                        child: const Text('Tracking',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildDoctorsTable(List<Map<String, dynamic>> doctors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading('C. Doctor Overview', doctors.length,
            Icons.medical_services_rounded),
        if (doctors.isEmpty)
          _emptyInline('No doctor referrals or appointments on this date.')
        else
          _tableShell(
            DataTable(
              headingRowHeight: 38,
              dataRowMinHeight: 42,
              dataRowMaxHeight: 52,
              columnSpacing: 20,
              headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              columns: const [
                DataColumn(label: Text('Doctor', style: _thStyle)),
                DataColumn(label: Text('Clinic & Contact', style: _thStyle)),
                DataColumn(label: Text('Activity', style: _thStyle)),
                DataColumn(label: Text('Visits', style: _thStyle)),
                DataColumn(label: Text('Action', style: _thStyle)),
              ],
              rows: doctors.map((d) {
                final phone = (d['clinicPhone'] ?? '').toString().trim();
                return DataRow(
                  cells: [
                    DataCell(
                      Column(
                        key: Key('cal_doctor_${d['doctorId'] ?? d['name']}'),
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((d['name'] ?? 'Doctor').toString(),
                              style: _tdBoldStyle),
                          if ((d['specialty'] ?? '').toString().isNotEmpty)
                            Text(d['specialty'].toString(),
                                style: _tdMutedStyle),
                        ],
                      ),
                    ),
                    DataCell(
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if ((d['clinicName'] ?? '').toString().isNotEmpty)
                            Text(d['clinicName'].toString(), style: _tdStyle),
                          if (phone.isNotEmpty)
                            SingleLinePhoneText(phone, style: _tdMutedStyle),
                        ],
                      ),
                    ),
                    DataCell(Text(
                      'Refs: ${d['referralsReceivedCount'] ?? 0}  •  Appts: ${d['appointmentsCount'] ?? 0}',
                      style: _tdStyle,
                    )),
                    DataCell(_statusPill(
                      '${d['completedVisitsCount'] ?? 0} Visits',
                      const Color(0xFF059669),
                    )),
                    DataCell(
                      TextButton(
                        onPressed: () => _openDoctorDetails(d),
                        child: const Text('Doctor Info',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildAppointmentsTable(List<Map<String, dynamic>> appointments) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading('D. Appointment & Visit Overview', appointments.length,
            Icons.calendar_month_rounded),
        if (appointments.isEmpty)
          _emptyInline('No appointments or visits recorded on this date.')
        else
          _tableShell(
            DataTable(
              headingRowHeight: 38,
              dataRowMinHeight: 42,
              dataRowMaxHeight: 52,
              columnSpacing: 20,
              headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              columns: const [
                DataColumn(label: Text('Patient', style: _thStyle)),
                DataColumn(label: Text('Doctor & Clinic', style: _thStyle)),
                DataColumn(label: Text('Slot / Mode', style: _thStyle)),
                DataColumn(label: Text('Visit Status', style: _thStyle)),
                DataColumn(label: Text('Action', style: _thStyle)),
              ],
              rows: appointments.map((a) {
                final visitStatus =
                    (a['visitStatus'] ?? a['status'] ?? 'Scheduled').toString();
                final isVisit = a['isCompletedVisit'] == true;
                return DataRow(
                  cells: [
                    DataCell(Text(
                      (a['patientName'] ?? 'Patient').toString(),
                      key: Key('cal_appt_${a['id']}'),
                      style: _tdBoldStyle,
                    )),
                    DataCell(
                      Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((a['doctorName'] ?? 'Doctor').toString(),
                              style: _tdStyle),
                          if ((a['clinicName'] ?? '').toString().isNotEmpty)
                            Text(a['clinicName'].toString(),
                                style: _tdMutedStyle),
                        ],
                      ),
                    ),
                    DataCell(Text(
                      '${a['timeSlot'] ?? 'Slot TBD'} (${a['consultationType'] ?? 'In-Person'})',
                      style: _tdStyle,
                    )),
                    DataCell(_statusPill(
                      visitStatus,
                      isVisit
                          ? const Color(0xFF059669)
                          : _statusColor((a['status'] ?? '').toString()),
                    )),
                    DataCell(
                      TextButton(
                        onPressed: () => _openAppointmentSheet(a),
                        child: const Text('Details',
                            style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildOtherActivitiesTable(List<Map<String, dynamic>> activities) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading('E. Other Application Activities', activities.length,
            Icons.history_rounded),
        if (activities.isEmpty)
          _emptyInline(
              'No registrations, assignments, or audit events recorded on this date.')
        else
          _tableShell(
            DataTable(
              headingRowHeight: 38,
              dataRowMinHeight: 42,
              dataRowMaxHeight: 52,
              columnSpacing: 20,
              headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
              columns: const [
                DataColumn(label: Text('Event', style: _thStyle)),
                DataColumn(label: Text('Category', style: _thStyle)),
                DataColumn(label: Text('Status', style: _thStyle)),
                DataColumn(label: Text('Time', style: _thStyle)),
                DataColumn(label: Text('Action', style: _thStyle)),
              ],
              rows: activities.map((e) {
                final entityType = (e['entityType'] ?? '').toString();
                final entityId = (e['entityId'] ?? '').toString();
                final canOpen = entityType == 'patient' && entityId.isNotEmpty;
                return DataRow(
                  cells: [
                    DataCell(
                      Column(
                        key: Key('cal_other_${e['id']}'),
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((e['title'] ?? 'Activity').toString(),
                              style: _tdBoldStyle),
                          if ((e['description'] ?? '').toString().isNotEmpty)
                            Text(e['description'].toString(),
                                style: _tdMutedStyle),
                        ],
                      ),
                    ),
                    DataCell(Text((e['category'] ?? 'Event').toString(),
                        style: _tdStyle)),
                    DataCell(_statusPill(
                      (e['status'] ?? 'RECORDED').toString(),
                      _statusColor((e['status'] ?? '').toString()),
                    )),
                    DataCell(Text((e['timeDisplay'] ?? '—').toString(),
                        style: _tdMutedStyle)),
                    DataCell(
                      canOpen
                          ? TextButton(
                              onPressed: () => _openPatientDetails(
                                patientId: entityId,
                                patientName: (e['patientName'] ??
                                        e['patient_name'] ??
                                        e['title'] ??
                                        'Patient')
                                    .toString(),
                              ),
                              child: const Text('Open',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700)),
                            )
                          : const Text('—', style: _tdMutedStyle),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _emptyInline(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
      ),
    );
  }

  Widget _statusPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  Color _statusColor(String status) {
    final s = status.trim().toLowerCase();
    if (s.contains('complet') ||
        s.contains('approv') ||
        s.contains('accept') ||
        s.contains('verif') ||
        s == 'active') {
      return const Color(0xFF059669);
    }
    if (s.contains('cancel') ||
        s.contains('reject') ||
        s.contains('declin') ||
        s.contains('no show')) {
      return AppTheme.gsRed;
    }
    if (s.contains('confirm') ||
        s.contains('assign') ||
        s.contains('progress')) {
      return const Color(0xFF2563EB);
    }
    return const Color(0xFFD97706);
  }

  List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static const TextStyle _thStyle = TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w800,
    color: Color(0xFF475569),
  );

  static const TextStyle _tdStyle = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    color: AppTheme.textDark,
  );

  static const TextStyle _tdBoldStyle = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w700,
    color: AppTheme.gsNavy,
  );

  static const TextStyle _tdMutedStyle = TextStyle(
    fontSize: 11,
    color: Color(0xFF64748B),
  );
}

class _DailyKpi {
  final String label;
  final String value;
  final Color accent;
  final IconData icon;

  const _DailyKpi(this.label, this.value, this.accent, this.icon);
}
