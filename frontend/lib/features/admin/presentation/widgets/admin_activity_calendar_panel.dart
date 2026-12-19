import 'package:flutter/material.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../patient/presentation/screens/doctor_profile_screen.dart' as public_profile;
import '../screens/patient_details_screen.dart';

/// GS HEALTH — Admin Activity Calendar (Daily Quick Review)
///
/// Displays a monthly activity calendar with date activity indicators and an inline
/// Selected-Date Daily Quick Review showing Referrals, Patients, Doctors,
/// Appointments & Visits (strictly distinguishing scheduled vs completed visits),
/// and Other Recorded Application Activities.
class AdminActivityCalendarPanel extends StatefulWidget {
  final PatientProblemService problemService;
  final String? initialDateYmd;

  const AdminActivityCalendarPanel({
    super.key,
    required this.problemService,
    this.initialDateYmd,
  });

  @override
  State<AdminActivityCalendarPanel> createState() => _AdminActivityCalendarPanelState();
}

class _AdminActivityCalendarPanelState extends State<AdminActivityCalendarPanel> {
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

  static const List<String> _weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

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
  String? _errorMessage;

  Map<String, Map<String, dynamic>> _daysMap = {};
  Map<String, dynamic> _monthlyTotals = {};
  Map<String, dynamic>? _dayDetail;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'All';
  int _activeSectionTab = 0; // 0: All, 1: Referrals, 2: Patients, 3: Doctors, 4: Appts & Visits, 5: Other

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _todayYmd = _formatYmd(now);
    if (widget.initialDateYmd != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(widget.initialDateYmd!)) {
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
      _errorMessage = null;
    });
    final res = await ApiService().fetchAdminActivityCalendarMonth(
      month: _formatYm(_visibleMonth),
      date: _selectedDate,
      search: _searchQuery,
      status: _statusFilter,
      includeDay: true,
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
        _errorMessage = null;
      });
    } else {
      setState(() {
        _isLoadingMonth = false;
        _errorMessage = (res['message'] ?? 'Unable to load Activity Calendar.').toString();
      });
    }
  }

  Future<void> _loadSelectedDayOnly() async {
    setState(() {
      _isLoadingDay = true;
      _errorMessage = null;
    });
    final res = await ApiService().fetchAdminActivityCalendarDay(
      date: _selectedDate,
      search: _searchQuery,
      status: _statusFilter,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _dayDetail = res;
        _isLoadingDay = false;
      });
    } else {
      setState(() {
        _isLoadingDay = false;
        _errorMessage = (res['message'] ?? 'Unable to load daily summary.').toString();
      });
    }
  }

  void _changeMonth(int delta) {
    final nextMonth = DateTime(_visibleMonth.year, _visibleMonth.month + delta, 1);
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
      if (patientPhone.trim().isNotEmpty && p.phone.trim() == patientPhone.trim()) {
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

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Material(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.medical_services_rounded, color: AppTheme.gsNavy),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        (docItem['name'] ?? 'Doctor').toString(),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                  ],
                ),
                const Divider(),
                if ((docItem['specialty'] ?? '').toString().isNotEmpty)
                  _metaRow('Specialty', docItem['specialty'].toString()),
                if ((docItem['qualification'] ?? '').toString().isNotEmpty)
                  _metaRow('Qualifications', docItem['qualification'].toString()),
                if ((docItem['clinicName'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic', docItem['clinicName'].toString()),
                if ((docItem['clinicPhone'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic Contact', docItem['clinicPhone'].toString(), isPhone: true),
                _metaRow('Referrals Received', '${docItem['referralsReceivedCount'] ?? 0}'),
                _metaRow('Appointments', '${docItem['appointmentsCount'] ?? 0} (${docItem['completedVisitsCount'] ?? 0} Completed Visits)'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openAppointmentSheet(Map<String, dynamic> appt) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Material(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.event_note_rounded, color: AppTheme.gsNavy),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Appointment & Visit Details',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                  ],
                ),
                const Divider(),
                _metaRow('Appointment ID', (appt['id'] ?? '').toString()),
                _metaRow('Patient', (appt['patientName'] ?? '').toString()),
                if ((appt['patientPhone'] ?? '').toString().isNotEmpty)
                  _metaRow('Patient Phone', appt['patientPhone'].toString(), isPhone: true),
                _metaRow('Doctor', (appt['doctorName'] ?? '').toString()),
                if ((appt['clinicName'] ?? '').toString().isNotEmpty)
                  _metaRow('Clinic', appt['clinicName'].toString()),
                _metaRow('Date & Time', '${appt['date'] ?? ''} • ${appt['timeSlot'] ?? 'TBD'}'),
                _metaRow('Consultation Mode', (appt['consultationType'] ?? 'In-Person').toString()),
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
            width: 132,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
            ),
          ),
          Expanded(
            child: isPhone
                ? SingleLinePhoneText(
                    value,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                  )
                : Text(
                    value,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textDark),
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
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeaderCard(),
          const SizedBox(height: 16),
          if (_errorMessage != null) _buildErrorBanner(_errorMessage!),
          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 980;
              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 390,
                      child: _buildMonthlyCalendarCard(),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _buildDailyQuickReviewCard(summary),
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildMonthlyCalendarCard(),
                  const SizedBox(height: 16),
                  _buildDailyQuickReviewCard(summary),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppTheme.gsNavy, Color(0xFF163F7A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 640;
          final titleRow = Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.event_available_rounded, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Activity Calendar — Daily Overview',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Select any date to inspect referrals, patients, doctors, appointments & visits',
                      style: TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          );
          final actions = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                key: const Key('admin_activity_cal_today_btn'),
                onPressed: _jumpToToday,
                icon: const Icon(Icons.today_rounded, size: 15, color: Colors.white),
                label: const Text('Today', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const Key('admin_activity_cal_refresh_btn'),
                tooltip: 'Refresh Activity Calendar',
                onPressed: _loadMonthAndDay,
                icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              ),
            ],
          );
          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleRow,
                const SizedBox(height: 10),
                actions,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleRow),
              const SizedBox(width: 12),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorBanner(String msg) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: AppTheme.gsRed, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(msg, style: const TextStyle(fontSize: 12.5, color: Color(0xFF991B1B), fontWeight: FontWeight.w600)),
          ),
          TextButton(onPressed: _loadMonthAndDay, child: const Text('Retry')),
        ],
      ),
    );
  }

  Widget _buildMonthlyCalendarCard() {
    final firstDayOfMonth = DateTime(_visibleMonth.year, _visibleMonth.month, 1);
    final daysInMonth = DateTime(_visibleMonth.year, _visibleMonth.month + 1, 0).day;
    final leadingBlanks = firstDayOfMonth.weekday % 7; // Sunday = 0
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Month Navigation Bar
          Row(
            children: [
              IconButton(
                key: const Key('admin_activity_cal_prev_month'),
                tooltip: 'Previous Month',
                onPressed: () => _changeMonth(-1),
                icon: const Icon(Icons.chevron_left_rounded, color: AppTheme.gsNavy),
              ),
              Expanded(
                child: Text(
                  '${_monthNames[_visibleMonth.month - 1]} ${_visibleMonth.year}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                key: const Key('admin_activity_cal_next_month'),
                tooltip: 'Next Month',
                onPressed: () => _changeMonth(1),
                icon: const Icon(Icons.chevron_right_rounded, color: AppTheme.gsNavy),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Monthly Totals Strip
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _miniLegendPill('Active Days: ${_monthlyTotals['activeDays'] ?? 0}', AppTheme.gsNavy),
              _miniLegendPill('Referrals: ${_monthlyTotals['referrals'] ?? 0}', const Color(0xFF2563EB)),
              _miniLegendPill('Appts: ${_monthlyTotals['appointments'] ?? 0}', const Color(0xFF059669)),
              _miniLegendPill('Visits: ${_monthlyTotals['completedVisits'] ?? 0}', const Color(0xFF0D9488)),
              _miniLegendPill('Reg: ${_monthlyTotals['registrations'] ?? 0}', const Color(0xFF7C3AED)),
            ],
          ),
          const SizedBox(height: 12),

          // Weekday Headers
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
                          color: AppTheme.textMuted,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 6),

          if (_isLoadingMonth)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator()),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: totalCells,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 5,
                crossAxisSpacing: 5,
                childAspectRatio: 0.76,
              ),
              itemBuilder: (context, index) {
                final dayNum = index - leadingBlanks + 1;
                if (dayNum < 1 || dayNum > daysInMonth) {
                  return const SizedBox.shrink();
                }
                final ymd = _formatYmd(DateTime(_visibleMonth.year, _visibleMonth.month, dayNum));
                final info = _daysMap[ymd];
                final hasActivity = info != null && info['hasActivity'] == true;
                final totalCount = (info?['totalActivities'] as num?)?.toInt() ?? 0;
                final hasRefs = ((info?['referralsCount'] as num?)?.toInt() ?? 0) > 0;
                final hasAppts = ((info?['appointmentsCount'] as num?)?.toInt() ?? 0) > 0;
                final hasReg = (((info?['patientRegistrationsCount'] as num?)?.toInt() ?? 0) +
                        ((info?['doctorRegistrationsCount'] as num?)?.toInt() ?? 0) +
                        ((info?['clinicRegistrationsCount'] as num?)?.toInt() ?? 0)) >
                    0;

                final isSelected = ymd == _selectedDate;
                final isToday = ymd == _todayYmd;

                return Material(
                  color: isSelected
                      ? AppTheme.gsNavy
                      : (hasActivity ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC)),
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    key: Key('admin_activity_cal_day_$ymd'),
                    onTap: () => _selectDate(ymd),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? AppTheme.gsNavy
                              : (isToday
                                  ? AppTheme.gsRed
                                  : (hasActivity ? const Color(0xFF93C5FD) : const Color(0xFFE2E8F0))),
                          width: isToday || isSelected ? 1.5 : 1,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$dayNum',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected || hasActivity ? FontWeight.w800 : FontWeight.w600,
                                color: isSelected ? Colors.white : AppTheme.textDark,
                              ),
                            ),
                            if (hasActivity) ...[
                              const SizedBox(height: 2),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (hasRefs) _dot(isSelected ? Colors.white : const Color(0xFF2563EB)),
                                  if (hasAppts) _dot(isSelected ? const Color(0xFF86EFAC) : const Color(0xFF059669)),
                                  if (hasReg) _dot(isSelected ? const Color(0xFFD8B4FE) : const Color(0xFF7C3AED)),
                                  if (!hasRefs && !hasAppts && !hasReg)
                                    _dot(isSelected ? Colors.white70 : const Color(0xFFF59E0B)),
                                ],
                              ),
                              if (totalCount > 0)
                                Text(
                                  '$totalCount',
                                  style: TextStyle(
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                    color: isSelected ? Colors.white70 : AppTheme.gsNavy,
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 10),
          // Indicator Legend
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _legendDotLabel(const Color(0xFF2563EB), 'Referrals'),
              _legendDotLabel(const Color(0xFF059669), 'Appointments/Visits'),
              _legendDotLabel(const Color(0xFF7C3AED), 'Registrations'),
              _legendDotLabel(const Color(0xFFF59E0B), 'Other Events'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: 5,
      height: 5,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }

  Widget _legendDotLabel(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _miniLegendPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
      ),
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

    return Container(
      key: const Key('admin_activity_cal_daily_panel'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Selected Date Title
          Row(
            children: [
              const Icon(Icons.summarize_rounded, color: AppTheme.gsNavy, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Daily Activity — ${_formatFriendlyDate(_selectedDate)}',
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const Text(
                      'Referrals, scheduled appointments, and completed visits are tracked separately from database timestamps.',
                      style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$totalEvents events',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Summary KPI Grid
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _kpiTile('Referrals', '${summary['referralsTotal'] ?? referrals.length}', const Color(0xFF2563EB), Icons.group_add_rounded),
              _kpiTile('Patients Reg.', '${summary['patientsRegistered'] ?? 0}', const Color(0xFF7C3AED), Icons.person_add_alt_1_rounded),
              _kpiTile('Doctors Active', '${summary['doctorsActiveCount'] ?? doctors.length}', const Color(0xFF0369A1), Icons.medical_services_rounded),
              _kpiTile('Appts Scheduled', '${apptTotals['scheduled'] ?? appointments.length}', AppTheme.gsNavy, Icons.calendar_today_rounded),
              _kpiTile('Completed Visits', '${apptTotals['completedVisits'] ?? 0}', const Color(0xFF059669), Icons.verified_rounded),
              _kpiTile('Pending Appts', '${apptTotals['pending'] ?? 0}', const Color(0xFFD97706), Icons.schedule_rounded),
              _kpiTile('Cancelled', '${apptTotals['cancelled'] ?? 0}', AppTheme.gsRed, Icons.cancel_outlined),
              _kpiTile('Other Events', '${summary['otherActivitiesCount'] ?? otherActivities.length}', const Color(0xFF475569), Icons.history_rounded),
            ],
          ),
          const SizedBox(height: 14),

          // Search + Status Filter Controls
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  key: const Key('admin_activity_cal_search_input'),
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search patient, doctor, referral ID...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                              _loadSelectedDayOnly();
                            },
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onSubmitted: (val) {
                    setState(() => _searchQuery = val.trim());
                    _loadSelectedDayOnly();
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: DropdownButtonFormField<String>(
                  key: const Key('admin_activity_cal_status_filter'),
                  initialValue: _statusFilter,
                  isDense: true,
                  decoration: InputDecoration(
                    labelText: 'Status',
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  items: _statusOptions
                      .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12.5))))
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
                icon: const Icon(Icons.filter_list_rounded, size: 16),
                label: const Text('Apply', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Section Filter Tabs
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _sectionChip(0, 'All Sections'),
                _sectionChip(1, 'Referrals (${referrals.length})'),
                _sectionChip(2, 'Patients (${patientItems.length})'),
                _sectionChip(3, 'Doctors (${doctors.length})'),
                _sectionChip(4, 'Appointments & Visits (${appointments.length})'),
                _sectionChip(5, 'Other Activities (${otherActivities.length})'),
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (_isLoadingDay)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (totalEvents == 0 && patientItems.isEmpty && doctors.isEmpty)
            _buildEmptyDayState()
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_activeSectionTab == 0 || _activeSectionTab == 1)
                  _buildReferralsSection(referrals),
                if (_activeSectionTab == 0 || _activeSectionTab == 2)
                  _buildPatientsSection(patientItems),
                if (_activeSectionTab == 0 || _activeSectionTab == 3)
                  _buildDoctorsSection(doctors),
                if (_activeSectionTab == 0 || _activeSectionTab == 4)
                  _buildAppointmentsSection(appointments),
                if (_activeSectionTab == 0 || _activeSectionTab == 5)
                  _buildOtherActivitiesSection(otherActivities),
              ],
            ),
        ],
      ),
    );
  }

  Widget _kpiTile(String label, String value, Color accent, IconData icon) {
    return Container(
      width: 132,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: accent),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: accent),
          ),
        ],
      ),
    );
  }

  Widget _sectionChip(int idx, String label) {
    final active = _activeSectionTab == idx;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: Key('admin_activity_cal_tab_$idx'),
        label: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AppTheme.gsNavy,
          ),
        ),
        selected: active,
        selectedColor: AppTheme.gsNavy,
        backgroundColor: const Color(0xFFF1F5F9),
        onSelected: (_) => setState(() => _activeSectionTab = idx),
      ),
    );
  }

  Widget _buildEmptyDayState() {
    return Container(
      key: const Key('admin_activity_cal_empty_state'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          const Icon(Icons.event_busy_rounded, size: 38, color: Color(0xFF94A3B8)),
          const SizedBox(height: 10),
          Text(
            'No activity recorded on ${_formatFriendlyDate(_selectedDate)}',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
          ),
          const SizedBox(height: 4),
          const Text(
            'Select a highlighted date on the calendar to review referrals, appointments, visits, and registrations.',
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
          Icon(icon, size: 17, color: AppTheme.gsNavy),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: const Color(0xFFE2E8F0),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text('$count', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.gsNavy)),
          ),
        ],
      ),
    );
  }

  Widget _buildReferralsSection(List<Map<String, dynamic>> referrals) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('A. Referral Overview', referrals.length, Icons.group_add_rounded),
        if (referrals.isEmpty)
          _emptyInline('No referrals recorded on this date.')
        else
          ...referrals.map((r) {
            final status = (r['status'] ?? 'Pending').toString();
            return _activityRowCard(
              key: Key('cal_referral_${r['id']}'),
              onTap: () => _openPatientDetails(
                patientId: (r['patientId'] ?? '').toString(),
                patientName: (r['patientName'] ?? 'Patient').toString(),
                patientPhone: (r['patientPhone'] ?? '').toString(),
              ),
              title: '${r['patientName'] ?? 'Patient'}  •  ${r['referralCode'] ?? r['id'] ?? ''}',
              subtitleLines: [
                'Referred by: ${r['referredByName'] ?? 'User'}${(r['referredByRole'] ?? '').toString().isNotEmpty ? ' (${r['referredByRole']})' : ''}',
                'Assigned Doctor: ${r['assignedDoctorName'] ?? 'Unassigned'}${(r['clinicName'] ?? '').toString().isNotEmpty ? ' • ${r['clinicName']}' : ''}',
                'Created: ${r['createdDateTime'] ?? r['createdTime'] ?? _selectedDate}',
              ],
              badgeText: status,
              badgeColor: _statusColor(status),
              trailingHint: 'View Patient',
            );
          }),
      ],
    );
  }

  Widget _buildPatientsSection(List<Map<String, dynamic>> patients) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('B. Patient Overview', patients.length, Icons.people_outline_rounded),
        if (patients.isEmpty)
          _emptyInline('No patient registrations, referrals, or visits on this date.')
        else
          ...patients.map((p) {
            final reg = p['registeredOnDate'] == true;
            final refs = (p['referralsCount'] as num?)?.toInt() ?? 0;
            final appts = (p['appointmentsCount'] as num?)?.toInt() ?? 0;
            final visits = (p['completedVisitsCount'] as num?)?.toInt() ?? 0;
            final visitStatus = (p['latestVisitStatus'] ?? 'No Visit Recorded').toString();
            return _activityRowCard(
              key: Key('cal_patient_${p['patientId'] ?? p['name']}'),
              onTap: () => _openPatientDetails(
                patientId: (p['patientId'] ?? '').toString(),
                patientName: (p['name'] ?? 'Patient').toString(),
                patientPhone: (p['phone'] ?? '').toString(),
                city: (p['city'] ?? '').toString(),
              ),
              title: (p['name'] ?? 'Patient').toString(),
              phone: (p['phone'] ?? '').toString(),
              subtitleLines: [
                if (reg) 'Registered on $_selectedDate ${(p['registeredTime'] ?? '').toString()}',
                'Referrals: $refs  •  Appointments: $appts  •  Completed Visits: $visits',
                if ((p['visitDoctors'] is List) && (p['visitDoctors'] as List).isNotEmpty)
                  'Doctors: ${(p['visitDoctors'] as List).join(', ')}',
              ],
              badgeText: visits > 0 ? 'Completed Visit' : (reg ? 'Registered' : visitStatus),
              badgeColor: visits > 0 ? const Color(0xFF059669) : (reg ? const Color(0xFF7C3AED) : AppTheme.gsNavy),
              trailingHint: 'Tracking',
            );
          }),
      ],
    );
  }

  Widget _buildDoctorsSection(List<Map<String, dynamic>> doctors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('C. Doctor Overview', doctors.length, Icons.medical_services_rounded),
        if (doctors.isEmpty)
          _emptyInline('No doctor referrals or appointments on this date.')
        else
          ...doctors.map((d) {
            final assignedPats = _asMapList(d['assignedPatients']);
            final patNames = assignedPats.map((p) => (p['name'] ?? '').toString()).where((n) => n.isNotEmpty).take(3).join(', ');
            return _activityRowCard(
              key: Key('cal_doctor_${d['doctorId'] ?? d['name']}'),
              onTap: () => _openDoctorDetails(d),
              title: '${d['name'] ?? 'Doctor'}${(d['specialty'] ?? '').toString().isNotEmpty ? ' • ${d['specialty']}' : ''}',
              phone: (d['clinicPhone'] ?? '').toString(),
              subtitleLines: [
                if ((d['clinicName'] ?? '').toString().isNotEmpty) 'Clinic: ${d['clinicName']}',
                'Referrals Received: ${d['referralsReceivedCount'] ?? 0}  •  Appointments: ${d['appointmentsCount'] ?? 0}  •  Completed Visits: ${d['completedVisitsCount'] ?? 0}',
                if (patNames.isNotEmpty) 'Patients: $patNames',
              ],
              badgeText: '${d['completedVisitsCount'] ?? 0} Visits',
              badgeColor: const Color(0xFF059669),
              trailingHint: 'Doctor Info',
            );
          }),
      ],
    );
  }

  Widget _buildAppointmentsSection(List<Map<String, dynamic>> appointments) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('D. Appointment & Visit Overview', appointments.length, Icons.calendar_month_rounded),
        if (appointments.isEmpty)
          _emptyInline('No appointments or visits recorded on this date.')
        else
          ...appointments.map((a) {
            final visitStatus = (a['visitStatus'] ?? a['status'] ?? 'Scheduled').toString();
            final isVisit = a['isCompletedVisit'] == true;
            return _activityRowCard(
              key: Key('cal_appt_${a['id']}'),
              onTap: () => _openAppointmentSheet(a),
              title: '${a['patientName'] ?? 'Patient'}  ->  ${a['doctorName'] ?? 'Doctor'}',
              subtitleLines: [
                'Date & Time: ${a['date'] ?? _selectedDate} • ${a['timeSlot'] ?? 'Slot TBD'} (${a['consultationType'] ?? 'In-Person'})',
                if ((a['clinicName'] ?? '').toString().isNotEmpty) 'Clinic: ${a['clinicName']}',
                'Appointment Status: ${a['status'] ?? 'PENDING'}  •  Visit Status: $visitStatus',
              ],
              badgeText: visitStatus,
              badgeColor: isVisit ? const Color(0xFF059669) : _statusColor((a['status'] ?? '').toString()),
              trailingHint: 'Details',
            );
          }),
      ],
    );
  }

  Widget _buildOtherActivitiesSection(List<Map<String, dynamic>> activities) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('E. Other Application Activities', activities.length, Icons.history_rounded),
        if (activities.isEmpty)
          _emptyInline('No registrations, assignments, or audit events recorded on this date.')
        else
          ...activities.map((e) {
            final entityType = (e['entityType'] ?? '').toString();
            final entityId = (e['entityId'] ?? '').toString();
            return _activityRowCard(
              key: Key('cal_other_${e['id']}'),
              onTap: entityType == 'patient' && entityId.isNotEmpty
                  ? () => _openPatientDetails(
                        patientId: entityId,
                        patientName: (e['patientName'] ??
                                e['patient_name'] ??
                                e['title'] ??
                                'Patient')
                            .toString(),
                      )
                  : null,
              title: (e['title'] ?? 'Activity').toString(),
              subtitleLines: [
                if ((e['description'] ?? '').toString().isNotEmpty) e['description'].toString(),
                'Category: ${e['category'] ?? 'Event'}${(e['timeDisplay'] ?? '').toString().isNotEmpty ? ' • ${e['timeDisplay']}' : ''}',
              ],
              badgeText: (e['status'] ?? 'RECORDED').toString(),
              badgeColor: _statusColor((e['status'] ?? '').toString()),
              trailingHint: entityType == 'patient' && entityId.isNotEmpty ? 'Open' : null,
            );
          }),
      ],
    );
  }

  Widget _emptyInline(String text) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
    );
  }

  Widget _activityRowCard({
    Key? key,
    VoidCallback? onTap,
    required String title,
    String phone = '',
    required List<String> subtitleLines,
    required String badgeText,
    required Color badgeColor,
    String? trailingHint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        key: key,
        color: const Color(0xFFFAFBFD),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: badgeColor),
                      ),
                    ),
                  ],
                ),
                if (phone.trim().isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(Icons.phone_outlined, size: 13, color: AppTheme.textMuted),
                      const SizedBox(width: 4),
                      Flexible(
                        child: SingleLinePhoneText(
                          phone.trim(),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                ...subtitleLines.map(
                  (line) => Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      line,
                      style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (onTap != null && trailingHint != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        trailingHint,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppTheme.primaryBlue),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.arrow_forward_ios_rounded, size: 11, color: AppTheme.primaryBlue),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _statusColor(String status) {
    final s = status.trim().toLowerCase();
    if (s.contains('complet') || s.contains('approv') || s.contains('accept') || s.contains('verif') || s == 'active') {
      return const Color(0xFF059669);
    }
    if (s.contains('cancel') || s.contains('reject') || s.contains('declin') || s.contains('no show')) {
      return AppTheme.gsRed;
    }
    if (s.contains('confirm') || s.contains('assign') || s.contains('progress')) {
      return const Color(0xFF2563EB);
    }
    return const Color(0xFFD97706);
  }

  List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
}
