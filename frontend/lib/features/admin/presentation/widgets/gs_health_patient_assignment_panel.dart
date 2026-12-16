import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import 'gs_health_assignment_timeline_dialog.dart';

class GsHealthPatientAssignmentPanel extends StatefulWidget {
  final PatientProblemService problemService;
  final VoidCallback onRefresh;

  const GsHealthPatientAssignmentPanel({
    super.key,
    required this.problemService,
    required this.onRefresh,
  });

  @override
  State<GsHealthPatientAssignmentPanel> createState() =>
      _GsHealthPatientAssignmentPanelState();
}

class _GsHealthPatientAssignmentPanelState
    extends State<GsHealthPatientAssignmentPanel> {
  final TextEditingController _patientSearchCtrl = TextEditingController();
  final TextEditingController _doctorSearchCtrl = TextEditingController();

  int _activeTab = 0; // 0 = Current Assignments, 1 = Assignment History
  String _patientSearchQuery = '';
  String _doctorSearchQuery = '';
  String _selectedDistrictFilter = 'All';
  String _selectedSourceFilter = 'ALL';
  String _selectedStatusFilter = 'ALL';
  bool _isRefreshing = false;

  @override
  void dispose() {
    _patientSearchCtrl.dispose();
    _doctorSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleRefresh() async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      await Future.wait([
        widget.problemService.syncAssignmentHistoryFromApi(),
        widget.problemService.syncAssignmentStatsFromApi(),
        widget.problemService.syncProblemRequestsFromApi(),
        widget.problemService.syncDoctorsFromApi(includeUnavailable: true),
      ]);
      widget.onRefresh();
    } finally {
      if (mounted) {
        setState(() => _isRefreshing = false);
      }
    }
  }

  void _clearFilters() {
    setState(() {
      _patientSearchCtrl.clear();
      _doctorSearchCtrl.clear();
      _patientSearchQuery = '';
      _doctorSearchQuery = '';
      _selectedDistrictFilter = 'All';
      _selectedSourceFilter = 'ALL';
      _selectedStatusFilter = 'ALL';
    });
  }

  bool get _hasActiveFilters =>
      _patientSearchQuery.isNotEmpty ||
      _doctorSearchQuery.isNotEmpty ||
      _selectedDistrictFilter != 'All' ||
      _selectedSourceFilter != 'ALL' ||
      _selectedStatusFilter != 'ALL';

  @override
  Widget build(BuildContext context) {
    final rawHistory = widget.problemService.assignmentHistory;
    final stats = widget.problemService.assignmentStats;

    // Build lookup indexes so even locally seeded/partial rows show complete real names & request state
    final patientsById = <String, PatientProfile>{};
    for (final p in widget.problemService.allPatients) {
      if (p.id.trim().isNotEmpty) {
        patientsById[p.id.trim()] = p;
      }
    }
    final doctorsById = <String, DoctorModel>{};
    for (final d in widget.problemService.allDoctors) {
      if (d.id.trim().isNotEmpty) doctorsById[d.id.trim()] = d;
      if (d.userId.trim().isNotEmpty) doctorsById[d.userId.trim()] = d;
    }
    final requestsById = <String, PatientConsultationRequest>{};
    for (final r in widget.problemService.requests) {
      if (r.id.trim().isNotEmpty) requestsById[r.id.trim()] = r;
    }
    final historyById = <String, Map<String, dynamic>>{};
    for (final h in rawHistory) {
      final hid = (h['id'] ?? '').toString().trim();
      if (hid.isNotEmpty) historyById[hid] = h;
    }

    // Track explicit superseded assignment IDs via previous_assignment_id links
    final explicitSupersededIds = <String>{};
    for (final h in rawHistory) {
      final prevId = (h['previous_assignment_id'] ?? '').toString().trim();
      if (prevId.isNotEmpty) explicitSupersededIds.add(prevId);
    }

    // Normalize all audit rows into unified view models
    final normalizedAll = rawHistory.map((raw) {
      return _normalizeRecord(
        raw,
        patientsById: patientsById,
        doctorsById: doctorsById,
        requestsById: requestsById,
        historyById: historyById,
        explicitSupersededIds: explicitSupersededIds,
      );
    }).toList();

    // Sort newest first chronologically for timeline/history display
    normalizedAll.sort((a, b) => b.timestamp.compareTo(a.timestamp));

    // Derive Current Assignments (strictly 1 latest valid assignment per logical consultation case)
    final Map<String, _NormalizedAssignmentRecord> currentByCase = {};
    for (final rec in normalizedAll) {
      if (!currentByCase.containsKey(rec.logicalCaseKey)) {
        currentByCase[rec.logicalCaseKey] = rec;
      } else {
        final existing = currentByCase[rec.logicalCaseKey]!;
        if (rec.timestamp.isAfter(existing.timestamp)) {
          currentByCase[rec.logicalCaseKey] = rec;
        }
      }
    }

    // Mark older rows within the same case as superseded for Tab 2 readability
    final currentWinnerIds = currentByCase.values.map((e) => e.id).toSet();
    final historyWithSupersededFlag = normalizedAll.map((rec) {
      final isSuperseded = rec.isSuperseded ||
          (rec.id.isNotEmpty && !currentWinnerIds.contains(rec.id));
      return rec.copyWith(isSuperseded: isSuperseded);
    }).toList();

    final currentList = currentByCase.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

    // Available districts for dropdown
    final districtSet = <String>{};
    for (final d in widget.problemService.districts) {
      final name = (d['name'] ?? '').toString().trim();
      if (name.isNotEmpty) districtSet.add(name);
    }
    for (final rec in normalizedAll) {
      if (rec.districtName.isNotEmpty &&
          rec.districtName.toLowerCase() != 'unassigned' &&
          rec.districtName.toLowerCase() != 'unknown') {
        districtSet.add(rec.districtName);
      }
    }
    final sortedDistricts = districtSet.toList()..sort();

    // Apply Search + Filter Predicates uniformly to BOTH tabs
    final filteredCurrent = currentList.where(_matchesFilters).toList();
    final filteredHistory =
        historyWithSupersededFlag.where(_matchesFilters).toList();

    // KPI Metrics (truthful backend stats or exact derived counts — never hardcoded dummies)
    final totalAssignmentsCount = _readIntStat(
          stats,
          const ['totalAssignments'],
        ) ??
        historyWithSupersededFlag.length;
    final currentAssignmentsCount = _readIntStat(
          stats,
          const ['currentAssignments'],
        ) ??
        currentList.length;
    final reassignedCasesCount = _readIntStat(
          stats,
          const ['reassignedCases'],
        ) ??
        historyWithSupersededFlag
            .where((r) => r.isReassignedEvent)
            .map((r) => r.logicalCaseKey)
            .toSet()
            .length;
    final directBookingsCount = _readIntStat(
          stats,
          const ['directPatientBookings', 'directBookings'],
        ) ??
        historyWithSupersededFlag
            .where((r) => r.source == 'PATIENT_DIRECT_BOOKING')
            .length;

    final activeDisplayList =
        _activeTab == 0 ? filteredCurrent : filteredHistory;

    return SingleChildScrollView(
      child: Container(
        padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.softBlueBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A012A58),
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. HEADER
          _buildHeader(),
          const SizedBox(height: 18),

          // 2. KPI SUMMARY CARDS (4 Clear Cards)
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final crossAxisCount = width >= 920
                  ? 4
                  : (width >= 540 ? 2 : 1);
              const spacing = 12.0;
              final itemWidth =
                  (width - (spacing * (crossAxisCount - 1))) / crossAxisCount;
              final cards = [
                _buildKpiCard(
                  label: 'Total Assignments',
                  value: '$totalAssignmentsCount',
                  subtitle: 'All historical audit records',
                  icon: Icons.assignment_outlined,
                  accent: AppTheme.gsNavy,
                  onTap: () {
                    _clearFilters();
                    setState(() => _activeTab = 1);
                  },
                ),
                _buildKpiCard(
                  label: 'Current Assignments',
                  value: '$currentAssignmentsCount',
                  subtitle: 'Latest valid doctor per case',
                  icon: Icons.verified_user_outlined,
                  accent: const Color(0xFF047857),
                  onTap: () => setState(() => _activeTab = 0),
                ),
                _buildKpiCard(
                  label: 'Reassigned Cases',
                  value: '$reassignedCasesCount',
                  subtitle: 'Tracked doctor changes',
                  icon: Icons.swap_horiz_rounded,
                  accent: const Color(0xFFD97706),
                  onTap: () => setState(() {
                    _selectedStatusFilter = 'REASSIGNED';
                    _activeTab = 1;
                  }),
                ),
                _buildKpiCard(
                  label: 'Direct Patient Bookings',
                  value: '$directBookingsCount',
                  subtitle: 'Booked directly in Patient App',
                  icon: Icons.person_pin_circle_outlined,
                  accent: const Color(0xFF2563EB),
                  onTap: () => setState(() {
                    _selectedSourceFilter = 'PATIENT_DIRECT_BOOKING';
                    _activeTab = 0;
                  }),
                ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: cards
                    .map((card) => SizedBox(width: itemWidth, child: card))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: 18),

          // 3. SEARCH & MULTI-FACET FILTER BAR
          _buildFiltersBar(sortedDistricts),
          const SizedBox(height: 18),

          // 4. TWO SEPARATE TABS (Current Assignments vs Assignment History)
          _buildTabSelector(
            currentCount: filteredCurrent.length,
            historyCount: filteredHistory.length,
          ),
          const SizedBox(height: 14),

          // 5. LIST BODY OR CLEAN EMPTY STATE
          if (activeDisplayList.isEmpty)
            _buildEmptyState()
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: activeDisplayList
                  .map(
                    (record) => Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _activeTab == 0
                          ? _buildCurrentAssignmentCard(record)
                          : _buildHistoryEventCard(record),
                    ),
                  )
                  .toList(),
            ),
        ],
      ),
    ),
    );
  }

  Widget _buildHeader() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 620;
        final titleBlock = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.gsNavy.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.fact_check_outlined,
                color: AppTheme.gsNavy,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Doctor Assignments & Change History',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textDark,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'View current patient-doctor assignments and track every doctor change.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textMedium,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

        final refreshButton = ElevatedButton.icon(
          onPressed: _isRefreshing ? null : _handleRefresh,
          icon: _isRefreshing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.refresh_rounded, size: 16),
          label: Text(_isRefreshing ? 'Refreshing...' : 'Refresh'),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.gsNavy,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );

        if (isCompact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleBlock,
              const SizedBox(height: 12),
              refreshButton,
            ],
          );
        }

        return Row(
          children: [
            Expanded(child: titleBlock),
            const SizedBox(width: 12),
            refreshButton,
          ],
        );
      },
    );
  }

  Widget _buildKpiCard({
    required String label,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.softBlueBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.softBlueBorder),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 20, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textDark,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: AppTheme.textMuted,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFiltersBar(List<String> districts) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.softBlueBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.softBlueBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 700;
          final searchWidth = isNarrow
              ? constraints.maxWidth
              : ((constraints.maxWidth - 24) / 3).clamp(190.0, 260.0);
          final dropdownWidth = isNarrow
              ? constraints.maxWidth
              : ((constraints.maxWidth - 24) / 3).clamp(170.0, 220.0);

          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: searchWidth,
                child: TextField(
                  controller: _patientSearchCtrl,
                  onChanged: (v) =>
                      setState(() => _patientSearchQuery = v.trim().toLowerCase()),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search patient name or mobile...',
                    prefixIcon: const Icon(Icons.person_search_outlined, size: 18),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.softBlueBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.softBlueBorder),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: searchWidth,
                child: TextField(
                  controller: _doctorSearchCtrl,
                  onChanged: (v) =>
                      setState(() => _doctorSearchQuery = v.trim().toLowerCase()),
                  style: const TextStyle(fontSize: 12.5),
                  decoration: InputDecoration(
                    hintText: 'Search doctor name...',
                    prefixIcon: const Icon(Icons.medical_services_outlined, size: 18),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.softBlueBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.softBlueBorder),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: dropdownWidth,
                child: DropdownButtonFormField<String>(
                  initialValue: sortedDistrictContains(_selectedDistrictFilter, districts)
                      ? _selectedDistrictFilter
                      : 'All',
                  isExpanded: true,
                  decoration: _filterDropdownDecoration('District'),
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                  items: [
                    const DropdownMenuItem(value: 'All', child: Text('All Districts')),
                    ...districts.map(
                      (d) => DropdownMenuItem(
                        value: d,
                        child: Text(d, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ],
                  onChanged: (val) =>
                      setState(() => _selectedDistrictFilter = val ?? 'All'),
                ),
              ),
              SizedBox(
                width: dropdownWidth,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedSourceFilter,
                  isExpanded: true,
                  decoration: _filterDropdownDecoration('Source'),
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Sources')),
                    DropdownMenuItem(
                        value: 'MAIN_ADMIN_ASSIGNMENT',
                        child: Text('Main Admin Assigned')),
                    DropdownMenuItem(
                        value: 'SUB_ADMIN_ASSIGNMENT',
                        child: Text('Coordinator Assigned')),
                    DropdownMenuItem(
                        value: 'PATIENT_DIRECT_BOOKING',
                        child: Text('Direct Patient Booking')),
                  ],
                  onChanged: (val) =>
                      setState(() => _selectedSourceFilter = val ?? 'ALL'),
                ),
              ),
              SizedBox(
                width: dropdownWidth,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedStatusFilter,
                  isExpanded: true,
                  decoration: _filterDropdownDecoration('Status'),
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark),
                  items: const [
                    DropdownMenuItem(value: 'ALL', child: Text('All Statuses')),
                    DropdownMenuItem(value: 'ASSIGNED', child: Text('Assigned')),
                    DropdownMenuItem(value: 'REASSIGNED', child: Text('Reassigned')),
                    DropdownMenuItem(
                        value: 'DENTIST_ACCEPTED', child: Text('Doctor Accepted')),
                    DropdownMenuItem(value: 'COMPLETED', child: Text('Completed')),
                    DropdownMenuItem(value: 'SUPERSEDED', child: Text('Superseded')),
                  ],
                  onChanged: (val) =>
                      setState(() => _selectedStatusFilter = val ?? 'ALL'),
                ),
              ),
              TextButton.icon(
                onPressed: _hasActiveFilters ? _clearFilters : null,
                icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                label: const Text('Clear Filters'),
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.gsNavy,
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  InputDecoration _filterDropdownDecoration(String label) {
    return InputDecoration(
      labelText: label,
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppTheme.softBlueBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppTheme.softBlueBorder),
      ),
    );
  }

  Widget _buildTabSelector({
    required int currentCount,
    required int historyCount,
  }) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _buildTabChip(
          index: 0,
          label: 'Current Assignments',
          count: currentCount,
          icon: Icons.verified_user_rounded,
        ),
        _buildTabChip(
          index: 1,
          label: 'Assignment History',
          count: historyCount,
          icon: Icons.history_rounded,
        ),
      ],
    );
  }

  Widget _buildTabChip({
    required int index,
    required String label,
    required int count,
    required IconData icon,
  }) {
    final isSelected = _activeTab == index;
    return InkWell(
      onTap: () => setState(() => _activeTab = index),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.gsNavy : AppTheme.softBlueBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppTheme.gsNavy : AppTheme.softBlueBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? Colors.white : AppTheme.textMedium,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : AppTheme.textDark,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isSelected
                    ? Colors.white.withValues(alpha: 0.2)
                    : AppTheme.gsNavy.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: isSelected ? Colors.white : AppTheme.gsNavy,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
      decoration: BoxDecoration(
        color: AppTheme.softBlueBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.softBlueBorder),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.assignment_late_outlined,
            size: 42,
            color: AppTheme.textMuted,
          ),
          const SizedBox(height: 10),
          Text(
            _hasActiveFilters
                ? 'No assignments match the selected filters'
                : 'No doctor assignments recorded yet',
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppTheme.textDark,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            _hasActiveFilters
                ? 'Try clearing search terms or changing the selected district, source, or status filter.'
                : 'Once patients book consultations or Main Admin / Coordinators assign doctors, current assignments and change history will appear here.',
            style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
            textAlign: TextAlign.center,
          ),
          if (_hasActiveFilters) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.filter_alt_off_outlined, size: 15),
              label: const Text('Clear Filters'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCurrentAssignmentCard(_NormalizedAssignmentRecord rec) {
    final sourceStyle = _sourceBadgeStyle(rec.source);
    final statusStyle = _currentStatusBadgeStyle(rec);
    final formattedDate = _formatDate(rec.rawTimestamp);
    final eligibility = _reassignEligibility(rec);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFBFD),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.softBlueBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Patient + District + Source + Status Badges
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                    child: Text(
                      rec.patientName.isNotEmpty
                          ? rec.patientName[0].toUpperCase()
                          : 'P',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rec.patientName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            color: AppTheme.textDark,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (rec.patientPhone.isNotEmpty)
                          Text(
                            rec.patientPhone,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textMedium,
                              fontWeight: FontWeight.w500,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              _pillBadge(
                label: rec.districtName,
                bg: const Color(0xFFF1F5F9),
                fg: AppTheme.textDark,
                icon: Icons.location_on_outlined,
              ),
              _pillBadge(
                label: sourceStyle.label,
                bg: sourceStyle.bg,
                fg: sourceStyle.fg,
              ),
              _pillBadge(
                label: statusStyle.label,
                bg: statusStyle.bg,
                fg: statusStyle.fg,
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Middle Details Box: Problem + Current Assigned Doctor + Specialty + Clinic + Date/By
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 620;
                final doctorSection = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CURRENT ASSIGNED DOCTOR',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppTheme.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rec.doctorName,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${rec.doctorSpecialty} • ${rec.clinicName}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.textMedium,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                );

                final metaSection = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CONSULTATION REQUEST & METADATA',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.5,
                        color: AppTheme.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      rec.problemCategory.isNotEmpty
                          ? rec.problemCategory
                          : (rec.source == 'PATIENT_DIRECT_BOOKING'
                              ? 'Direct Patient Booking'
                              : 'General Medical Consultation'),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textDark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Assigned: $formattedDate • By ${rec.assignedByName}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textMedium,
                      ),
                    ),
                  ],
                );

                if (isWide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: doctorSection),
                      const SizedBox(width: 16),
                      Expanded(child: metaSection),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    doctorSection,
                    const SizedBox(height: 10),
                    const Divider(height: 1),
                    const SizedBox(height: 10),
                    metaSection,
                  ],
                );
              },
            ),
          ),

          // Reassignment summary banner if previously changed
          if (rec.previousDoctorName != null &&
              rec.previousDoctorName!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFDE68A)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.swap_horiz_rounded,
                    size: 16,
                    color: Color(0xFFB45309),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      rec.reason.isNotEmpty
                          ? 'Previously ${rec.previousDoctorName} → ${rec.doctorName} • Reason: ${rec.reason}'
                          : 'Previously ${rec.previousDoctorName} → ${rec.doctorName}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else if (rec.reason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Reason: ${rec.reason}',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textMedium,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Action Row
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => GsHealthAssignmentTimelineDialog.show(
                  context,
                  patientId: rec.patientId,
                  patientName: rec.patientName,
                ),
                icon: const Icon(Icons.timeline_rounded, size: 16),
                label: const Text('View History'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.gsNavy,
                  side: const BorderSide(color: AppTheme.softBlueBorder),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (eligibility.allowed)
                ElevatedButton.icon(
                  onPressed: () => _showReassignDoctorDialog(rec),
                  icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                  label: const Text('Reassign Doctor'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                _pillBadge(
                  label: 'Read-only History (${eligibility.blockReason})',
                  bg: const Color(0xFFF1F5F9),
                  fg: AppTheme.textMedium,
                  icon: Icons.lock_outline_rounded,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryEventCard(_NormalizedAssignmentRecord rec) {
    final sourceStyle = _sourceBadgeStyle(rec.source);
    final isSuperseded = rec.isSuperseded;
    final formattedDate = _formatDate(rec.rawTimestamp);
    final isTransfer =
        rec.previousDoctorName != null && rec.previousDoctorName!.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isSuperseded ? const Color(0xFFF8FAFC) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSuperseded
              ? const Color(0xFFE2E8F0)
              : (isTransfer
                  ? const Color(0xFFFDE68A)
                  : AppTheme.softBlueBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Badges
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                rec.patientName,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textDark,
                ),
              ),
              if (rec.patientPhone.isNotEmpty)
                Text(
                  rec.patientPhone,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textMedium,
                  ),
                ),
              _pillBadge(
                label: rec.districtName,
                bg: const Color(0xFFF1F5F9),
                fg: AppTheme.textDark,
              ),
              _pillBadge(
                label: sourceStyle.label,
                bg: sourceStyle.bg,
                fg: sourceStyle.fg,
              ),
              _pillBadge(
                label: isSuperseded
                    ? 'Superseded (Read-only)'
                    : (isTransfer ? 'Reassigned (Current)' : 'Active'),
                bg: isSuperseded
                    ? const Color(0xFFE2E8F0)
                    : (isTransfer
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFDCFCE7)),
                fg: isSuperseded
                    ? const Color(0xFF475569)
                    : (isTransfer
                        ? const Color(0xFFB45309)
                        : const Color(0xFF15803D)),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Before -> After Change Block
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isSuperseded
                  ? Colors.white.withValues(alpha: 0.7)
                  : AppTheme.softBlueBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.softBlueBorder),
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isTransfer) ...[
                  Text(
                    rec.previousDoctorName!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMedium,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: Color(0xFFD97706),
                  ),
                  Text(
                    rec.doctorName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.gsNavy,
                    ),
                  ),
                ] else ...[
                  const Text(
                    'Initial Assignment:',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textMedium,
                    ),
                  ),
                  Text(
                    rec.doctorName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.gsNavy,
                    ),
                  ),
                ],
                Text(
                  '(${rec.doctorSpecialty} • ${rec.clinicName})',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Metadata & Reason
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.access_time_rounded,
                      size: 14, color: AppTheme.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    formattedDate,
                    style: const TextStyle(
                        fontSize: 11.5, color: AppTheme.textMedium),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_outline_rounded,
                      size: 14, color: AppTheme.textMuted),
                  const SizedBox(width: 4),
                  Text(
                    'Changed by: ${rec.assignedByName}',
                    style: const TextStyle(
                        fontSize: 11.5, color: AppTheme.textMedium),
                  ),
                ],
              ),
              if (rec.problemCategory.isNotEmpty)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.medical_information_outlined,
                        size: 14, color: AppTheme.textMuted),
                    const SizedBox(width: 4),
                    Text(
                      rec.problemCategory,
                      style: const TextStyle(
                          fontSize: 11.5, color: AppTheme.textMedium),
                    ),
                  ],
                ),
            ],
          ),
          if (rec.reason.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: ${rec.reason}',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.textDark,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => GsHealthAssignmentTimelineDialog.show(
                context,
                patientId: rec.patientId,
                patientName: rec.patientName,
              ),
              icon: const Icon(Icons.timeline_rounded, size: 15),
              label: const Text('View Patient Timeline'),
              style: TextButton.styleFrom(
                foregroundColor: AppTheme.gsNavy,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pillBadge({
    required String label,
    required Color bg,
    required Color fg,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: fg,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showReassignDoctorDialog(_NormalizedAssignmentRecord rec) async {
    final scaffoldMessenger = ScaffoldMessenger.of(context);
    final allDoctors = widget.problemService.allDoctors;
    // Filter to verified/approved active non-deleted doctors, excluding current doctor
    final eligibleDoctors = allDoctors.where((d) {
      if (d.isDeleted) return false;
      final vStatus = d.verificationStatus.trim().toUpperCase();
      if (vStatus != 'VERIFIED' && vStatus != 'APPROVED') return false;
      final dStatus = d.status.trim().toUpperCase();
      if (dStatus == 'SUSPENDED' ||
          dStatus == 'DEACTIVATED' ||
          dStatus == 'INACTIVE' ||
          dStatus == 'REJECTED') {
        return false;
      }
      if (rec.doctorId.isNotEmpty &&
          (d.id.trim() == rec.doctorId || d.userId.trim() == rec.doctorId)) {
        return false;
      }
      return true;
    }).toList();

    DoctorModel? selectedDoc;
    final reasonCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    bool confirmUnavailable = false;
    bool isSubmitting = false;
    String? errorMsg;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (context, setModalState) {
          final selectedUnavailable =
              selectedDoc != null && !_isDoctorAvailable(selectedDoc!);

          return AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(Icons.swap_horiz_rounded, color: AppTheme.gsNavy),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Reassign Doctor',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Context Box
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.softBlueBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.softBlueBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Patient: ${rec.patientName}',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Current Doctor: ${rec.doctorName} (${rec.clinicName})',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    if (errorMsg != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          errorMsg!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFB91C1C),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],

                    const Text(
                      'Select New Approved Doctor',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    if (eligibleDoctors.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: const Text(
                          'No other approved active doctors are available in directory. Refresh or approve a specialist first.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF92400E),
                          ),
                        ),
                      )
                    else
                      DropdownButtonFormField<DoctorModel>(
                        initialValue: selectedDoc,
                        isExpanded: true,
                        hint: const Text('Choose replacement doctor'),
                        decoration: InputDecoration(
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        items: eligibleDoctors.map((d) {
                          final avail = _isDoctorAvailable(d);
                          return DropdownMenuItem<DoctorModel>(
                            value: d,
                            child: Text(
                              '${d.name} (${d.specialty}) • ${d.clinicName}${avail ? '' : ' [Unavailable]'}',
                              style: const TextStyle(fontSize: 12.5),
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                        }).toList(),
                        onChanged: (d) {
                          setModalState(() {
                            selectedDoc = d;
                            confirmUnavailable = false;
                            errorMsg = null;
                          });
                        },
                      ),

                    if (selectedUnavailable) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFF59E0B)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.warning_amber_rounded,
                                    size: 16, color: Color(0xFFB45309)),
                                SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Selected doctor is currently marked Unavailable/Busy.',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: () => setModalState(
                                () => confirmUnavailable = !confirmUnavailable,
                              ),
                              borderRadius: BorderRadius.circular(8),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Checkbox(
                                      value: confirmUnavailable,
                                      onChanged: (val) => setModalState(
                                        () => confirmUnavailable = val ?? false,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    const SizedBox(width: 6),
                                    const Expanded(
                                      child: Text(
                                        'Confirm assigning this unavailable doctor anyway',
                                        style: TextStyle(fontSize: 11.5),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    const Text(
                      'Reason for Reassignment *',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: reasonCtrl,
                      maxLines: 2,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        hintText:
                            'e.g., Doctor A unavailable; reassigning to Doctor B',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      style: const TextStyle(fontSize: 12.5),
                      decoration: InputDecoration(
                        labelText: 'Optional Coordinator Notes',
                        hintText: 'Additional handoff notes for new doctor',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting
                    ? null
                    : () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: (isSubmitting ||
                        selectedDoc == null ||
                        (selectedUnavailable && !confirmUnavailable))
                    ? null
                    : () async {
                        final reasonText = reasonCtrl.text.trim();
                        if (reasonText.isEmpty) {
                          setModalState(() => errorMsg =
                              'Please enter a clear reason for reassigning the doctor.');
                          return;
                        }
                        setModalState(() {
                          isSubmitting = true;
                          errorMsg = null;
                        });
                        final res =
                            await widget.problemService.reassignPatient(
                          patientId: rec.patientId,
                          newDentistId: selectedDoc!.id,
                          requestId: rec.requestId,
                          previousAssignmentId: rec.id,
                          reason: reasonText,
                          notes: notesCtrl.text.trim().isNotEmpty
                              ? notesCtrl.text.trim()
                              : null,
                          confirmUnavailable: confirmUnavailable,
                          expectedUpdatedAt: rec.expectedUpdatedAt,
                        );

                        if (res['success'] == true) {
                          if (dialogCtx.mounted) {
                            Navigator.of(dialogCtx).pop();
                          }
                          widget.onRefresh();
                          scaffoldMessenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                'Reassigned ${rec.patientName} to ${selectedDoc!.name}. Notifications sent to Patient, previous doctor, and new doctor.',
                              ),
                              backgroundColor: const Color(0xFF15803D),
                            ),
                          );
                        } else {
                          if (!dialogCtx.mounted) return;
                          setModalState(() {
                            isSubmitting = false;
                            errorMsg = res['message']?.toString() ??
                                'Failed to reassign patient.';
                          });
                        }
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                ),
                child: Text(
                  isSubmitting ? 'Reassigning...' : 'Confirm Reassignment',
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  _NormalizedAssignmentRecord _normalizeRecord(
    Map<String, dynamic> h, {
    required Map<String, PatientProfile> patientsById,
    required Map<String, DoctorModel> doctorsById,
    required Map<String, PatientConsultationRequest> requestsById,
    required Map<String, Map<String, dynamic>> historyById,
    required Set<String> explicitSupersededIds,
  }) {
    final id = (h['id'] ?? '').toString().trim();
    final patientId = (h['patient_id'] ?? h['patientId'] ?? '').toString().trim();
    final doctorId =
        (h['doctor_id'] ?? h['dentist_id'] ?? '').toString().trim();
    final requestId = (h['request_id'] ?? h['requestId'] ?? '').toString().trim();
    final appointmentId =
        (h['appointment_id'] ?? h['appointmentId'] ?? '').toString().trim();
    final prevAssignmentId =
        (h['previous_assignment_id'] ?? '').toString().trim();

    final patientProfile = patientsById[patientId];
    final doctorProfile = doctorsById[doctorId];
    final linkedReq = requestId.isNotEmpty ? requestsById[requestId] : null;
    final prevHistoryRow =
        prevAssignmentId.isNotEmpty ? historyById[prevAssignmentId] : null;
    final prevDocId = (prevHistoryRow?['doctor_id'] ??
            prevHistoryRow?['dentist_id'] ??
            '')
        .toString()
        .trim();
    final prevDocProfile = prevDocId.isNotEmpty ? doctorsById[prevDocId] : null;

    String patientName = (h['patient_name'] ??
            (h['patient'] is Map ? h['patient']['name'] : '') ??
            '')
        .toString()
        .trim();
    if (patientName.isEmpty || patientName.toLowerCase() == 'patient') {
      if (patientProfile != null &&
          patientProfile.name.trim().isNotEmpty &&
          patientProfile.name.trim().toLowerCase() != 'patient') {
        patientName = patientProfile.name.trim();
      } else if (linkedReq != null &&
          linkedReq.patientName.trim().isNotEmpty &&
          linkedReq.patientName.trim().toLowerCase() != 'patient') {
        patientName = linkedReq.patientName.trim();
      } else {
        patientName = 'Patient';
      }
    }

    String patientPhone = (h['patient_phone'] ??
            (h['patient'] is Map ? h['patient']['phone'] : '') ??
            '')
        .toString()
        .trim();
    if (patientPhone.isEmpty) {
      patientPhone = patientProfile?.phone.trim() ??
          linkedReq?.patientPhone.trim() ??
          '';
    }

    String doctorName = (h['doctor_name'] ??
            h['dentist_name'] ??
            (h['dentist'] is Map ? h['dentist']['name'] : '') ??
            '')
        .toString()
        .trim();
    if (doctorName.isEmpty ||
        doctorName == 'Dr. Specialist' ||
        doctorName == 'Dental Specialist') {
      if (doctorProfile != null && doctorProfile.name.trim().isNotEmpty) {
        doctorName = doctorProfile.name.trim();
      } else {
        doctorName = 'Dr. Specialist';
      }
    }

    String doctorSpecialty = (h['doctor_specialty'] ?? '').toString().trim();
    if (doctorSpecialty.isEmpty && doctorProfile != null) {
      doctorSpecialty = doctorProfile.specialty.trim();
    }
    if (doctorSpecialty.isEmpty) doctorSpecialty = 'General Medicine';

    String clinicName = (h['clinic_name'] ?? '').toString().trim();
    if (clinicName.isEmpty && doctorProfile != null) {
      clinicName = doctorProfile.clinicName.trim();
    }
    if (clinicName.isEmpty) clinicName = 'GS HEALTH Care Center';

    String? previousDoctorName = (h['previous_doctor_name'] ??
            h['previous_dentist_name'] ??
            '')
        .toString()
        .trim();
    if (previousDoctorName.isEmpty && prevHistoryRow != null) {
      previousDoctorName = (prevHistoryRow['doctor_name'] ??
              prevHistoryRow['dentist_name'] ??
              prevDocProfile?.name ??
              '')
          .toString()
          .trim();
    }
    if (previousDoctorName.isEmpty) previousDoctorName = null;

    String districtName = (h['district_name'] ?? '').toString().trim();
    if (districtName.isEmpty ||
        districtName.toLowerCase() == 'unknown' ||
        districtName.toLowerCase() == 'unassigned') {
      final pDist = (patientProfile?.district ?? '').trim();
      final rDist = (linkedReq?.district ?? '').trim();
      districtName = pDist.isNotEmpty
          ? pDist
          : (rDist.isNotEmpty ? rDist : 'Unassigned');
    }

    final rawTimestamp =
        (h['created_at'] ?? h['timestamp'] ?? '').toString().trim();
    final timestamp = DateTime.tryParse(rawTimestamp) ?? DateTime.fromMillisecondsSinceEpoch(0);

    final assignmentStatus =
        (h['status'] ?? 'ASSIGNED').toString().trim().toUpperCase();
    final rawReqStatus =
        (h['request_status'] ?? linkedReq?.status ?? '').toString().trim().toUpperCase();
    final requestStatus = _normalizeRequestStatus(rawReqStatus);

    final reason =
        (h['assignment_reason'] ?? h['reason'] ?? '').toString().trim();
    final problemCategory = (h['problem_category'] ??
            linkedReq?.problemCategory ??
            '')
        .toString()
        .trim();
    final assignedByName =
        (h['assigned_by_name'] ?? 'Main Admin').toString().trim();
    final source =
        (h['assignment_source'] ?? 'MAIN_ADMIN_ASSIGNMENT').toString().trim();
    final isSuperseded = h['is_superseded'] == true ||
        (id.isNotEmpty && explicitSupersededIds.contains(id));

    final logicalCaseKey = (h['logical_case_key'] ?? '').toString().trim().isNotEmpty
        ? (h['logical_case_key'] ?? '').toString().trim()
        : (requestId.isNotEmpty
            ? 'req:$requestId'
            : (appointmentId.isNotEmpty
                ? 'appt:$appointmentId'
                : 'standalone:${id.isNotEmpty ? id : "$patientId:$doctorId:$source"}'));

    final expectedUpdatedAt =
        (h['request_updated_at'] ?? '').toString().trim();

    return _NormalizedAssignmentRecord(
      id: id,
      logicalCaseKey: logicalCaseKey,
      patientId: patientId,
      patientName: patientName,
      patientPhone: patientPhone,
      doctorId: doctorId,
      doctorName: doctorName,
      doctorSpecialty: doctorSpecialty,
      clinicName: clinicName,
      previousDoctorName: previousDoctorName,
      districtName: districtName,
      requestId: requestId.isNotEmpty ? requestId : null,
      expectedUpdatedAt: expectedUpdatedAt.isNotEmpty ? expectedUpdatedAt : null,
      problemCategory: problemCategory,
      reason: reason,
      assignedByName: assignedByName.isNotEmpty ? assignedByName : 'Main Admin',
      source: source,
      assignmentStatus: assignmentStatus,
      requestStatus: requestStatus,
      isSuperseded: isSuperseded,
      isReassignedEvent:
          assignmentStatus == 'REASSIGNED' || prevAssignmentId.isNotEmpty,
      rawTimestamp: rawTimestamp,
      timestamp: timestamp,
    );
  }

  bool _matchesFilters(_NormalizedAssignmentRecord rec) {
    if (_patientSearchQuery.isNotEmpty) {
      final matchesPatient =
          rec.patientName.toLowerCase().contains(_patientSearchQuery) ||
              rec.patientPhone.toLowerCase().contains(_patientSearchQuery) ||
              rec.patientId.toLowerCase().contains(_patientSearchQuery);
      if (!matchesPatient) return false;
    }

    if (_doctorSearchQuery.isNotEmpty) {
      final matchesDoctor =
          rec.doctorName.toLowerCase().contains(_doctorSearchQuery) ||
              (rec.previousDoctorName
                      ?.toLowerCase()
                      .contains(_doctorSearchQuery) ??
                  false) ||
              rec.clinicName.toLowerCase().contains(_doctorSearchQuery);
      if (!matchesDoctor) return false;
    }

    if (_selectedDistrictFilter != 'All' &&
        rec.districtName.toLowerCase() !=
            _selectedDistrictFilter.toLowerCase()) {
      return false;
    }

    if (_selectedSourceFilter != 'ALL' && rec.source != _selectedSourceFilter) {
      return false;
    }

    if (_selectedStatusFilter != 'ALL') {
      if (_selectedStatusFilter == 'SUPERSEDED') {
        return rec.isSuperseded;
      } else if (_selectedStatusFilter == 'DENTIST_ACCEPTED') {
        return rec.requestStatus == 'DENTIST_ACCEPTED' ||
            rec.requestStatus == 'CONFIRMED' ||
            rec.requestStatus == 'ACCEPTED';
      } else if (_selectedStatusFilter == 'COMPLETED') {
        return rec.requestStatus == 'COMPLETED' ||
            rec.requestStatus == 'CLOSED' ||
            rec.assignmentStatus == 'COMPLETED';
      } else if (_selectedStatusFilter == 'REASSIGNED') {
        return rec.isReassignedEvent || rec.assignmentStatus == 'REASSIGNED';
      } else if (_selectedStatusFilter == 'ASSIGNED') {
        return !rec.isSuperseded &&
            rec.assignmentStatus != 'REASSIGNED' &&
            rec.requestStatus != 'COMPLETED' &&
            rec.requestStatus != 'CLOSED' &&
            rec.requestStatus != 'DENTIST_ACCEPTED' &&
            rec.requestStatus != 'CONFIRMED' &&
            rec.requestStatus != 'ACCEPTED';
      }
    }

    return true;
  }

  _ReassignEligibility _reassignEligibility(_NormalizedAssignmentRecord rec) {
    if (rec.isSuperseded) {
      return const _ReassignEligibility(false, 'Superseded');
    }
    if (rec.source == 'PATIENT_DIRECT_BOOKING' &&
        (rec.requestId == null || rec.requestId!.isEmpty)) {
      return const _ReassignEligibility(false, 'Direct Patient Booking');
    }
    if (rec.requestId == null || rec.requestId!.isEmpty) {
      return const _ReassignEligibility(false, 'No Linked Request');
    }
    if (rec.requestStatus == 'COMPLETED' ||
        rec.requestStatus == 'CLOSED' ||
        rec.assignmentStatus == 'COMPLETED') {
      return const _ReassignEligibility(false, 'Completed');
    }
    if (rec.requestStatus == 'CANCELLED' ||
        rec.assignmentStatus == 'CANCELLED') {
      return const _ReassignEligibility(false, 'Cancelled');
    }
    if (rec.requestStatus == 'DENTIST_ACCEPTED' ||
        rec.requestStatus == 'CONFIRMED' ||
        rec.requestStatus == 'ACCEPTED') {
      return const _ReassignEligibility(false, 'Doctor Accepted');
    }
    return const _ReassignEligibility(true, '');
  }

  String _normalizeRequestStatus(String raw) {
    final s = raw.trim().toUpperCase();
    if (s == 'CONFIRMED' || s == 'ACCEPTED') return 'DENTIST_ACCEPTED';
    if (s == 'DOCTOR ASSIGNED') return 'DENTIST_ASSIGNED';
    return s;
  }

  bool _isDoctorAvailable(DoctorModel d) {
    if (!d.isAvailable) return false;
    final st = d.status.trim().toLowerCase();
    return st != 'unavailable' && st != 'offline' && st != 'busy';
  }

  int? _readIntStat(Map<String, dynamic> stats, List<String> keys) {
    for (final k in keys) {
      if (stats.containsKey(k) && stats[k] != null) {
        final parsed = int.tryParse(stats[k].toString());
        if (parsed != null) return parsed;
      }
    }
    return null;
  }

  bool sortedDistrictContains(String val, List<String> list) {
    return val == 'All' || list.contains(val);
  }

  _BadgeStyle _sourceBadgeStyle(String source) {
    switch (source) {
      case 'PATIENT_DIRECT_BOOKING':
        return const _BadgeStyle(
          label: 'Direct Booking',
          bg: Color(0xFFDBEAFE),
          fg: Color(0xFF1D4ED8),
        );
      case 'SUB_ADMIN_ASSIGNMENT':
        return const _BadgeStyle(
          label: 'Coordinator',
          bg: Color(0xFFCCFBF1),
          fg: Color(0xFF0F766E),
        );
      default:
        return const _BadgeStyle(
          label: 'Main Admin',
          bg: Color(0xFFEDE9FE),
          fg: Color(0xFF6D28D9),
        );
    }
  }

  _BadgeStyle _currentStatusBadgeStyle(_NormalizedAssignmentRecord rec) {
    if (rec.requestStatus == 'COMPLETED' ||
        rec.requestStatus == 'CLOSED' ||
        rec.assignmentStatus == 'COMPLETED') {
      return const _BadgeStyle(
        label: 'Completed',
        bg: Color(0xFFE2E8F0),
        fg: Color(0xFF334155),
      );
    }
    if (rec.requestStatus == 'CANCELLED' ||
        rec.assignmentStatus == 'CANCELLED') {
      return const _BadgeStyle(
        label: 'Cancelled',
        bg: Color(0xFFFEE2E2),
        fg: Color(0xFFB91C1C),
      );
    }
    if (rec.requestStatus == 'DENTIST_ACCEPTED' ||
        rec.requestStatus == 'CONFIRMED' ||
        rec.requestStatus == 'ACCEPTED') {
      return const _BadgeStyle(
        label: 'Doctor Accepted',
        bg: Color(0xFFDCFCE7),
        fg: Color(0xFF15803D),
      );
    }
    if (rec.isReassignedEvent) {
      return const _BadgeStyle(
        label: 'Reassigned • Active',
        bg: Color(0xFFFEF3C7),
        fg: Color(0xFFB45309),
      );
    }
    return const _BadgeStyle(
      label: 'Assigned',
      bg: Color(0xFFDCFCE7),
      fg: Color(0xFF15803D),
    );
  }

  String _formatDate(String raw) {
    if (raw.isEmpty) return 'Just now';
    try {
      final dt = DateTime.parse(raw).toLocal();
      const months = [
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
        'Dec'
      ];
      final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final amPm = dt.hour >= 12 ? 'PM' : 'AM';
      final minStr = dt.minute.toString().padLeft(2, '0');
      return '${dt.day} ${months[dt.month - 1]} ${dt.year}, $hour12:$minStr $amPm';
    } catch (_) {
      return raw;
    }
  }
}

class _NormalizedAssignmentRecord {
  final String id;
  final String logicalCaseKey;
  final String patientId;
  final String patientName;
  final String patientPhone;
  final String doctorId;
  final String doctorName;
  final String doctorSpecialty;
  final String clinicName;
  final String? previousDoctorName;
  final String districtName;
  final String? requestId;
  final String? expectedUpdatedAt;
  final String problemCategory;
  final String reason;
  final String assignedByName;
  final String source;
  final String assignmentStatus;
  final String requestStatus;
  final bool isSuperseded;
  final bool isReassignedEvent;
  final String rawTimestamp;
  final DateTime timestamp;

  const _NormalizedAssignmentRecord({
    required this.id,
    required this.logicalCaseKey,
    required this.patientId,
    required this.patientName,
    required this.patientPhone,
    required this.doctorId,
    required this.doctorName,
    required this.doctorSpecialty,
    required this.clinicName,
    required this.previousDoctorName,
    required this.districtName,
    required this.requestId,
    required this.expectedUpdatedAt,
    required this.problemCategory,
    required this.reason,
    required this.assignedByName,
    required this.source,
    required this.assignmentStatus,
    required this.requestStatus,
    required this.isSuperseded,
    required this.isReassignedEvent,
    required this.rawTimestamp,
    required this.timestamp,
  });

  _NormalizedAssignmentRecord copyWith({bool? isSuperseded}) {
    return _NormalizedAssignmentRecord(
      id: id,
      logicalCaseKey: logicalCaseKey,
      patientId: patientId,
      patientName: patientName,
      patientPhone: patientPhone,
      doctorId: doctorId,
      doctorName: doctorName,
      doctorSpecialty: doctorSpecialty,
      clinicName: clinicName,
      previousDoctorName: previousDoctorName,
      districtName: districtName,
      requestId: requestId,
      expectedUpdatedAt: expectedUpdatedAt,
      problemCategory: problemCategory,
      reason: reason,
      assignedByName: assignedByName,
      source: source,
      assignmentStatus: assignmentStatus,
      requestStatus: requestStatus,
      isSuperseded: isSuperseded ?? this.isSuperseded,
      isReassignedEvent: isReassignedEvent,
      rawTimestamp: rawTimestamp,
      timestamp: timestamp,
    );
  }
}

class _BadgeStyle {
  final String label;
  final Color bg;
  final Color fg;
  const _BadgeStyle({required this.label, required this.bg, required this.fg});
}

class _ReassignEligibility {
  final bool allowed;
  final String blockReason;
  const _ReassignEligibility(this.allowed, this.blockReason);
}
