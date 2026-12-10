import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/single_line_phone_text.dart';

/// Complete Admin Patient Directory & Tracking List (Phase 2.1).
/// Responsive across laptop/tablet (DataTable) and mobile (structured tracking cards).
/// Displays 100% real backend patient records with zero dummy fallback data.
class AdminPatientDirectoryPanel extends StatefulWidget {
  final List<PatientProfile> patients;
  final List<Map<String, dynamic>> districts;
  final List<DoctorModel> doctors;
  final PatientProblemService problemService;
  final VoidCallback onAddPatient;
  final ValueChanged<PatientProfile> onOpenPatient;
  final void Function(PatientProfile patient, String displayName)? onRemovePatient;
  final VoidCallback? onRefresh;
  final bool isLoading;

  const AdminPatientDirectoryPanel({
    super.key,
    required this.patients,
    required this.districts,
    required this.doctors,
    required this.problemService,
    required this.onAddPatient,
    required this.onOpenPatient,
    this.onRemovePatient,
    this.onRefresh,
    this.isLoading = false,
  });

  @override
  State<AdminPatientDirectoryPanel> createState() => _AdminPatientDirectoryPanelState();
}

class _AdminPatientDirectoryPanelState extends State<AdminPatientDirectoryPanel> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _stateFilter = 'All States';
  String _districtFilter = 'All Districts';
  String _locationFilter = 'All Locations';
  String _statusFilter = 'All Statuses';
  String _doctorFilter = 'All Doctors';
  String _assignmentFilter = 'All'; // All | Assigned | Unassigned
  DateTimeRange? _registrationDateRange;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool get _hasActiveFilters =>
      _searchQuery.trim().isNotEmpty ||
      _stateFilter != 'All States' ||
      _districtFilter != 'All Districts' ||
      _locationFilter != 'All Locations' ||
      _statusFilter != 'All Statuses' ||
      _doctorFilter != 'All Doctors' ||
      _assignmentFilter != 'All' ||
      _registrationDateRange != null;

  void _clearAllFilters() {
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _stateFilter = 'All States';
      _districtFilter = 'All Districts';
      _locationFilter = 'All Locations';
      _statusFilter = 'All Statuses';
      _doctorFilter = 'All Doctors';
      _assignmentFilter = 'All';
      _registrationDateRange = null;
    });
  }

  Future<void> _pickRegistrationDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _registrationDateRange,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppTheme.gsNavy,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: AppTheme.textDark,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && mounted) {
      setState(() => _registrationDateRange = picked);
    }
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Not Recorded';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final local = dt.toLocal();
    return '${local.day.toString().padLeft(2, '0')} ${months[local.month - 1]} ${local.year}';
  }

  String _shortPatientId(String id) {
    final clean = id.trim();
    if (clean.isEmpty) return 'N/A';
    if (clean.length <= 10) return clean.toUpperCase();
    return '${clean.substring(0, 8).toUpperCase()}…';
  }

  /// Resolves assigned doctor name from backend hydration or live local requests/assignments.
  ({String? id, String name}) _resolveAssignedDoctor(PatientProfile patient) {
    if ((patient.assignedDoctorName ?? '').trim().isNotEmpty) {
      return (id: patient.assignedDoctorId, name: patient.assignedDoctorName!.trim());
    }
    final assignedDoc = widget.problemService.getAssignedDoctorForPatient(patient);
    if (assignedDoc != null && assignedDoc.name.trim().isNotEmpty) {
      return (id: assignedDoc.id, name: assignedDoc.name.trim());
    }
    return (id: null, name: '');
  }

  String _resolveLatestAppointmentStatus(PatientProfile patient) {
    if ((patient.latestAppointmentStatus ?? '').trim().isNotEmpty) {
      return patient.latestAppointmentStatus!.trim().toUpperCase();
    }
    final latestReq = widget.problemService.getLatestRequestForPatient(patient);
    if (latestReq != null && latestReq.status.trim().isNotEmpty) {
      return latestReq.status.trim();
    }
    return 'No Appointments';
  }

  String _resolvePatientStatus(PatientProfile patient, bool isAssigned) {
    final raw = patient.trackingStatus.trim();
    if (raw.isNotEmpty && raw.toLowerCase() != 'registered') {
      return raw;
    }
    final acct = patient.accountStatus.trim().toUpperCase();
    if (acct == 'INACTIVE' || acct == 'DEACTIVATED' || acct == 'SUSPENDED' || acct == 'BLOCKED') {
      return '${acct[0]}${acct.substring(1).toLowerCase()}';
    }
    if (isAssigned) return 'Assigned';
    return 'Registered';
  }

  ({Color bg, Color fg}) _statusBadgeColors(String status) {
    final s = status.trim().toLowerCase();
    if (s.contains('treatment') || s.contains('confirmed') || s.contains('in_progress')) {
      return (bg: const Color(0xFFE0F2FE), fg: const Color(0xFF0369A1));
    }
    if (s.contains('completed')) {
      return (bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D));
    }
    if (s.contains('assigned')) {
      return (bg: const Color(0xFFEDE9FE), fg: const Color(0xFF6D28D9));
    }
    if (s.contains('pending')) {
      return (bg: const Color(0xFFFEF3C7), fg: const Color(0xFFB45309));
    }
    if (s.contains('cancel') || s.contains('reject') || s.contains('inactive') || s.contains('deactivated')) {
      return (bg: const Color(0xFFFEE2E2), fg: const Color(0xFFB91C1C));
    }
    return (bg: const Color(0xFFF1F5F9), fg: const Color(0xFF334155));
  }

  @override
  Widget build(BuildContext context) {
    final allPatients = widget.patients;
    final allDistricts = widget.districts;

    // Build dynamic filter options strictly from real data
    final availableStates = <String>{
      for (final d in allDistricts)
        if ((d['state'] ?? '').toString().trim().isNotEmpty) (d['state'] ?? '').toString().trim(),
      for (final p in allPatients)
        if (p.state.trim().isNotEmpty) p.state.trim(),
    }.toList()
      ..sort();
    final stateOptions = <String>['All States', ...availableStates];
    final effectiveStateFilter = stateOptions.contains(_stateFilter) ? _stateFilter : 'All States';

    final stateFilteredDistricts = allDistricts.where((d) {
      if (effectiveStateFilter == 'All States') return true;
      return (d['state'] ?? '').toString().trim().toLowerCase() == effectiveStateFilter.toLowerCase();
    }).toList();

    final districtItems = <DropdownMenuItem<String>>[
      const DropdownMenuItem(
        value: 'All Districts',
        child: Text('All Districts', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
      ),
      ...stateFilteredDistricts.map((d) {
        final dId = (d['id'] ?? '').toString();
        final dName = (d['name'] ?? 'District').toString();
        return DropdownMenuItem<String>(
          value: dId,
          child: Text(dName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        );
      }),
      const DropdownMenuItem(
        value: 'UNVERIFIED',
        child: Text('Unverified / Missing District', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFFFE3434))),
      ),
    ];
    final validDistrictValues = districtItems.map((e) => e.value).toSet();
    final effectiveDistrictFilter = validDistrictValues.contains(_districtFilter) ? _districtFilter : 'All Districts';

    final availableLocations = <String>{
      for (final p in allPatients)
        if (p.city.trim().isNotEmpty && p.city.trim() != '--') p.city.trim(),
    }.toList()
      ..sort();
    final locationOptions = <String>['All Locations', ...availableLocations];
    final effectiveLocationFilter = locationOptions.contains(_locationFilter) ? _locationFilter : 'All Locations';

    // Collect assigned doctors + directory doctors for filter dropdown
    final doctorNameById = <String, String>{};
    for (final d in widget.doctors) {
      if (d.id.trim().isNotEmpty && d.name.trim().isNotEmpty) {
        doctorNameById[d.id.trim()] = d.name.trim();
      }
    }
    for (final p in allPatients) {
      final assigned = _resolveAssignedDoctor(p);
      if ((assigned.id ?? '').isNotEmpty && assigned.name.isNotEmpty) {
        doctorNameById.putIfAbsent(assigned.id!, () => assigned.name);
      }
    }
    final sortedDoctorEntries = doctorNameById.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final validDoctorValues = {'All Doctors', ...sortedDoctorEntries.map((e) => e.key)};
    final effectiveDoctorFilter = validDoctorValues.contains(_doctorFilter) ? _doctorFilter : 'All Doctors';

    const statusOptions = <String>[
      'All Statuses',
      'Registered',
      'Pending Review',
      'Assigned',
      'Appointment Pending',
      'In Treatment',
      'Completed',
      'Inactive',
    ];
    final effectiveStatusFilter = statusOptions.contains(_statusFilter) ? _statusFilter : 'All Statuses';

    // Apply all filters
    int assignedTotalCount = 0;
    int unassignedTotalCount = 0;
    int inTreatmentTotalCount = 0;

    final enrichedRows = <({
      PatientProfile patient,
      String displayName,
      String phone,
      String email,
      String cityLocation,
      String districtState,
      bool isDistrictVerified,
      String status,
      String? assignedDoctorId,
      String assignedDoctorName,
      String latestAppointmentStatus,
    })>[];

    for (final patient in allPatients) {
      final resolved = widget.problemService.resolvePatientDistrictStrict(
        districtId: patient.districtId,
        district: patient.district,
        city: patient.city,
        state: patient.state,
        pincode: patient.pincode,
      );
      final assignedDoc = _resolveAssignedDoctor(patient);
      final isAssigned = assignedDoc.name.isNotEmpty;
      final patientStatus = _resolvePatientStatus(patient, isAssigned);
      final latestApptStatus = _resolveLatestAppointmentStatus(patient);

      if (isAssigned) {
        assignedTotalCount++;
      } else {
        unassignedTotalCount++;
      }
      if (patientStatus == 'In Treatment' || patientStatus == 'Completed') {
        inTreatmentTotalCount++;
      }

      // Filter: State
      if (effectiveStateFilter != 'All States') {
        final pState = (resolved.state ?? patient.state).trim().toLowerCase();
        if (pState != effectiveStateFilter.toLowerCase()) continue;
      }
      // Filter: District
      if (effectiveDistrictFilter == 'UNVERIFIED') {
        if (resolved.isVerified) continue;
      } else if (effectiveDistrictFilter != 'All Districts') {
        if (!resolved.isVerified ||
            (resolved.districtId ?? '').toLowerCase() != effectiveDistrictFilter.toLowerCase()) {
          continue;
        }
      }
      // Filter: Location / City
      if (effectiveLocationFilter != 'All Locations') {
        if (patient.city.trim().toLowerCase() != effectiveLocationFilter.toLowerCase()) continue;
      }
      // Filter: Patient Status
      if (effectiveStatusFilter != 'All Statuses') {
        if (patientStatus.toLowerCase() != effectiveStatusFilter.toLowerCase()) continue;
      }
      // Filter: Assignment Status
      if (_assignmentFilter == 'Assigned' && !isAssigned) continue;
      if (_assignmentFilter == 'Unassigned' && isAssigned) continue;
      // Filter: Assigned Doctor
      if (effectiveDoctorFilter != 'All Doctors') {
        final matchesDocId = (assignedDoc.id ?? '').trim() == effectiveDoctorFilter;
        final targetName = (doctorNameById[effectiveDoctorFilter] ?? '').toLowerCase();
        final matchesDocName = targetName.isNotEmpty && assignedDoc.name.toLowerCase() == targetName;
        if (!matchesDocId && !matchesDocName) continue;
      }
      // Filter: Registration Date Range
      if (_registrationDateRange != null) {
        final created = patient.createdAt?.toLocal();
        if (created == null) continue;
        final start = DateTime(
          _registrationDateRange!.start.year,
          _registrationDateRange!.start.month,
          _registrationDateRange!.start.day,
        );
        final end = DateTime(
          _registrationDateRange!.end.year,
          _registrationDateRange!.end.month,
          _registrationDateRange!.end.day,
          23,
          59,
          59,
        );
        if (created.isBefore(start) || created.isAfter(end)) continue;
      }
      // Filter: Search (name, mobile number, patient ID, email, location, district, assigned doctor)
      final q = _searchQuery.trim().toLowerCase();
      if (q.isNotEmpty) {
        final matchesSearch = patient.id.toLowerCase().contains(q) ||
            patient.name.toLowerCase().contains(q) ||
            patient.phone.toLowerCase().contains(q) ||
            patient.email.toLowerCase().contains(q) ||
            patient.city.toLowerCase().contains(q) ||
            patient.address.toLowerCase().contains(q) ||
            (resolved.districtName ?? patient.district ?? '').toLowerCase().contains(q) ||
            (resolved.state ?? patient.state).toLowerCase().contains(q) ||
            patient.pincode.toLowerCase().contains(q) ||
            assignedDoc.name.toLowerCase().contains(q);
        if (!matchesSearch) continue;
      }

      final displayName = patient.name.trim().isNotEmpty
          ? patient.name.trim()
          : (patient.email.isNotEmpty ? patient.email.split('@').first : 'Patient');
      final phone = patient.phone.trim().isNotEmpty ? patient.phone.trim() : 'Not provided';
      final email = (patient.email.trim().isNotEmpty && patient.email != '--') ? patient.email.trim() : '—';
      final cityParts = [
        if (patient.city.trim().isNotEmpty && patient.city.trim() != '--') patient.city.trim(),
        if (patient.pincode.trim().isNotEmpty && patient.pincode.trim() != '--') patient.pincode.trim(),
      ];
      final cityLocation = cityParts.isNotEmpty ? cityParts.join(' • ') : 'Not provided';
      final districtState = resolved.isVerified && (resolved.districtName ?? '').isNotEmpty
          ? '${resolved.districtName}${(resolved.state ?? '').isNotEmpty ? " (${resolved.state})" : ""}'
          : 'Unverified';

      enrichedRows.add((
        patient: patient,
        displayName: displayName,
        phone: phone,
        email: email,
        cityLocation: cityLocation,
        districtState: districtState,
        isDistrictVerified: resolved.isVerified,
        status: patientStatus,
        assignedDoctorId: assignedDoc.id,
        assignedDoctorName: isAssigned ? assignedDoc.name : 'Unassigned',
        latestAppointmentStatus: latestApptStatus,
      ));
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 760;

        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header Bar
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Patients Directory & Tracking',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Showing ${enrichedRows.length} of ${allPatients.length} registered patients',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (widget.onRefresh != null) ...[
                    IconButton(
                      tooltip: 'Refresh patient tracking data',
                      onPressed: widget.onRefresh,
                      icon: const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
                    ),
                  ],
                  const SizedBox(width: 4),
                  ElevatedButton.icon(
                    onPressed: widget.onAddPatient,
                    icon: const Icon(Icons.add, size: 16, color: Colors.white),
                    label: const Text('Add Patient', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      elevation: 1,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Real-Data Summary Metrics Strip
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _buildKpiTile('Total Patients', '${allPatients.length}', Icons.people_alt_rounded, const Color(0xFF012A58)),
                  _buildKpiTile('Assigned', '$assignedTotalCount', Icons.medical_services_rounded, const Color(0xFF6D28D9)),
                  _buildKpiTile('Unassigned', '$unassignedTotalCount', Icons.person_search_rounded, const Color(0xFFB45309)),
                  _buildKpiTile('Active / Completed', '$inTreatmentTotalCount', Icons.verified_rounded, const Color(0xFF15803D)),
                ],
              ),
              const SizedBox(height: 12),

              // Comprehensive Search & Filters Card
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Search Field (Name, Mobile, Patient ID, Location)
                    TextField(
                      key: const Key('admin_patients_search_field'),
                      controller: _searchController,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        hintText: 'Search by patient name, mobile number, patient ID, email, or city...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.gsNavy),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close_rounded, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        filled: true,
                        fillColor: const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Assigned / Unassigned Chips + Registration Date Range + Clear Button
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final mode in const ['All', 'Assigned', 'Unassigned'])
                          ChoiceChip(
                            key: Key('admin_patients_assignment_${mode.toLowerCase()}'),
                            label: Text(mode, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: _assignmentFilter == mode ? Colors.white : AppTheme.textDark)),
                            selected: _assignmentFilter == mode,
                            selectedColor: AppTheme.gsNavy,
                            backgroundColor: const Color(0xFFF1F5F9),
                            onSelected: (_) => setState(() => _assignmentFilter = mode),
                          ),
                        OutlinedButton.icon(
                          key: const Key('admin_patients_date_range_filter'),
                          onPressed: _pickRegistrationDateRange,
                          icon: const Icon(Icons.date_range_rounded, size: 16, color: AppTheme.gsNavy),
                          label: Text(
                            _registrationDateRange == null
                                ? 'Registration Date Range'
                                : '${_formatDate(_registrationDateRange!.start)} – ${_formatDate(_registrationDateRange!.end)}',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            side: BorderSide(color: _registrationDateRange != null ? AppTheme.gsNavy : const Color(0xFFCBD5E1)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                        if (_hasActiveFilters)
                          TextButton.icon(
                            key: const Key('admin_patients_clear_filters'),
                            onPressed: _clearAllFilters,
                            icon: const Icon(Icons.filter_alt_off_rounded, size: 16, color: Color(0xFFDC2626)),
                            label: const Text('Clear Filters', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFDC2626))),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Responsive Dropdown Filters Grid
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _buildFilterBox(
                          isCompact: isCompact,
                          maxWidth: constraints.maxWidth,
                          child: DropdownButtonFormField<String>(
                            key: const Key('admin_patients_status_filter'),
                            initialValue: effectiveStatusFilter,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            decoration: _dropdownDecoration('Patient Status'),
                            items: statusOptions
                                .map((st) => DropdownMenuItem<String>(
                                      value: st,
                                      child: Text(st, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _statusFilter = v);
                            },
                          ),
                        ),
                        _buildFilterBox(
                          isCompact: isCompact,
                          maxWidth: constraints.maxWidth,
                          child: DropdownButtonFormField<String>(
                            key: const Key('admin_patients_doctor_filter'),
                            initialValue: effectiveDoctorFilter,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            decoration: _dropdownDecoration('Assigned Doctor'),
                            items: [
                              const DropdownMenuItem(
                                value: 'All Doctors',
                                child: Text('All Doctors', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                              ),
                              ...sortedDoctorEntries.map((e) => DropdownMenuItem<String>(
                                    value: e.key,
                                    child: Text(e.value, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                  )),
                            ],
                            onChanged: (v) {
                              if (v != null) setState(() => _doctorFilter = v);
                            },
                          ),
                        ),
                        _buildFilterBox(
                          isCompact: isCompact,
                          maxWidth: constraints.maxWidth,
                          child: DropdownButtonFormField<String>(
                            key: const Key('admin_patients_location_filter'),
                            initialValue: effectiveLocationFilter,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            decoration: _dropdownDecoration('City / Location'),
                            items: locationOptions
                                .map((loc) => DropdownMenuItem<String>(
                                      value: loc,
                                      child: Text(loc, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) setState(() => _locationFilter = v);
                            },
                          ),
                        ),
                        _buildFilterBox(
                          isCompact: isCompact,
                          maxWidth: constraints.maxWidth,
                          child: DropdownButtonFormField<String>(
                            key: const Key('admin_patients_state_filter'),
                            initialValue: effectiveStateFilter,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            decoration: _dropdownDecoration('State'),
                            items: stateOptions
                                .map((st) => DropdownMenuItem<String>(
                                      value: st,
                                      child: Text(st, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                                    ))
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() {
                                  _stateFilter = v;
                                  _districtFilter = 'All Districts';
                                });
                              }
                            },
                          ),
                        ),
                        _buildFilterBox(
                          isCompact: isCompact,
                          maxWidth: constraints.maxWidth,
                          child: DropdownButtonFormField<String>(
                            key: const Key('admin_patients_district_filter'),
                            initialValue: effectiveDistrictFilter,
                            isExpanded: true,
                            dropdownColor: Colors.white,
                            decoration: _dropdownDecoration('District'),
                            items: districtItems,
                            onChanged: (v) {
                              if (v != null) setState(() => _districtFilter = v);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Loading / Empty / Data Views
              if (widget.isLoading && allPatients.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(36),
                    child: CircularProgressIndicator(color: AppTheme.gsNavy),
                  ),
                )
              else if (enrichedRows.isEmpty)
                Container(
                  key: const Key('admin_patients_empty_state'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.people_outline_rounded, size: 42, color: AppTheme.textMuted),
                      const SizedBox(height: 10),
                      Text(
                        allPatients.isEmpty ? 'No Registered Patients Found' : 'No Patients Match Selected Filters',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        allPatients.isEmpty
                            ? 'Click "+ Add Patient" above to register a patient directly into GS Health.'
                            : 'Adjust or clear the search, status, doctor, date, or location filters.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                )
              else if (isCompact)
                // Mobile / Narrow Responsive Cards (Zero Horizontal Overflow)
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: enrichedRows.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, idx) {
                    final row = enrichedRows[idx];
                    final statusColors = _statusBadgeColors(row.status);
                    final apptColors = _statusBadgeColors(row.latestAppointmentStatus);
                    return InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => widget.onOpenPatient(row.patient),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.1),
                                  child: Text(
                                    row.displayName.isNotEmpty ? row.displayName[0].toUpperCase() : 'P',
                                    style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.gsNavy),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        row.displayName,
                                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        'ID: ${_shortPatientId(row.patient.id)} • Reg: ${_formatDate(row.patient.createdAt)}',
                                        style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _buildStatusPill(row.status, statusColors.bg, statusColors.fg),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                const Icon(Icons.phone_outlined, size: 14, color: AppTheme.textMuted),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: SingleLinePhoneText(
                                    row.phone,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                                  ),
                                ),
                              ],
                            ),
                            if (row.email != '—') ...[
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  const Icon(Icons.email_outlined, size: 14, color: AppTheme.textMuted),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      row.email,
                                      style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                const Icon(Icons.location_on_outlined, size: 14, color: AppTheme.textMuted),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${row.cityLocation} • ${row.districtState}',
                                    style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _buildMetaChip(Icons.medical_services_outlined, row.assignedDoctorName),
                                _buildStatusPill('Appt: ${row.latestAppointmentStatus}', apptColors.bg, apptColors.fg),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    onPressed: () => widget.onOpenPatient(row.patient),
                                    icon: const Icon(Icons.track_changes_rounded, size: 15, color: Colors.white),
                                    label: const Text('Track Patient', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.gsNavy,
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                    ),
                                  ),
                                ),
                                if (widget.onRemovePatient != null) ...[
                                  const SizedBox(width: 8),
                                  IconButton(
                                    tooltip: 'Remove patient',
                                    onPressed: () => widget.onRemovePatient!(row.patient, row.displayName),
                                    icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626), size: 20),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                )
              else
                // Desktop / Tablet DataTable
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      showCheckboxColumn: false,
                      headingRowColor: WidgetStateProperty.all(const Color(0xFFF8FAFC)),
                      columnSpacing: 18,
                      columns: const [
                        DataColumn(label: Text('Patient & ID', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Mobile', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Email', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('City / Location', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Registered', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Patient Status', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Assigned Doctor', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Latest Appointment', style: TextStyle(fontWeight: FontWeight.bold))),
                        DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.bold))),
                      ],
                      rows: enrichedRows.map((row) {
                        final statusColors = _statusBadgeColors(row.status);
                        final apptColors = _statusBadgeColors(row.latestAppointmentStatus);
                        return DataRow(
                          onSelectChanged: (_) => widget.onOpenPatient(row.patient),
                          cells: [
                            DataCell(
                              SizedBox(
                                width: 170,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      row.displayName,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.gsNavy),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    Text(
                                      'ID: ${_shortPatientId(row.patient.id)}',
                                      style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            DataCell(
                              SingleLinePhoneText(
                                row.phone,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                              ),
                            ),
                            DataCell(
                              SizedBox(
                                width: 150,
                                child: Text(row.email, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted), overflow: TextOverflow.ellipsis),
                              ),
                            ),
                            DataCell(
                              SizedBox(
                                width: 165,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(row.cityLocation, style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark), overflow: TextOverflow.ellipsis),
                                    Text(
                                      row.districtState,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: row.isDistrictVerified ? const Color(0xFF15803D) : const Color(0xFFDC2626),
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            DataCell(Text(_formatDate(row.patient.createdAt), style: const TextStyle(fontSize: 12, color: AppTheme.textDark))),
                            DataCell(_buildStatusPill(row.status, statusColors.bg, statusColors.fg)),
                            DataCell(
                              SizedBox(
                                width: 140,
                                child: Text(
                                  row.assignedDoctorName,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: row.assignedDoctorName == 'Unassigned' ? FontWeight.w500 : FontWeight.w700,
                                    color: row.assignedDoctorName == 'Unassigned' ? AppTheme.textMuted : AppTheme.gsNavy,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            DataCell(_buildStatusPill(row.latestAppointmentStatus, apptColors.bg, apptColors.fg)),
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ElevatedButton.icon(
                                    onPressed: () => widget.onOpenPatient(row.patient),
                                    icon: const Icon(Icons.visibility_rounded, size: 14, color: Colors.white),
                                    label: const Text('Track', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Colors.white)),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppTheme.gsNavy,
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                    ),
                                  ),
                                  if (widget.onRemovePatient != null) ...[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: 'Remove patient',
                                      onPressed: () => widget.onRemovePatient!(row.patient, row.displayName),
                                      icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterBox({required bool isCompact, required double maxWidth, required Widget child}) {
    final width = isCompact ? double.infinity : ((maxWidth - 96) / 3).clamp(180.0, 260.0);
    return SizedBox(width: width, child: child);
  }

  InputDecoration _dropdownDecoration(String label) {
    return InputDecoration(
      labelText: label,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFFE2E8F0))),
    );
  }

  Widget _buildKpiTile(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: color)),
              Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPill(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: fg),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _buildMetaChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: AppTheme.gsNavy),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.textDark),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
