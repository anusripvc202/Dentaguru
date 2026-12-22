import 'package:flutter/material.dart';
import '../../../../core/constants/permissions.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../widgets/admin_patient_tracking_tabs.dart';
import '../widgets/gs_health_assignment_timeline_dialog.dart';

class PatientDetailsScreen extends StatefulWidget {
  final PatientProfile patient;
  final Function(BuildContext, PatientConsultationRequest, {DoctorModel? preSelectedDoctor})? onAssignDoctor;

  const PatientDetailsScreen({
    super.key,
    required this.patient,
    this.onAssignDoctor,
  });

  @override
  State<PatientDetailsScreen> createState() => _PatientDetailsScreenState();
}

class _PatientDetailsScreenState extends State<PatientDetailsScreen> {
  final PatientProblemService _problemService = PatientProblemService();
  bool _isRefreshing = false;
  bool _isLoadingTracking = true;
  String? _trackingError;
  Map<String, dynamic>? _trackingData;
  int _selectedDoctorFilterIndex = 0; // 0: All Dentists, 1: Location / Pincode Matches, 2: Language Matches

  // Expand / Collapse View Details Toggles
  bool _isPatientDetailsExpanded = false;
  bool _isAssignedDentistDetailsExpanded = false;
  final Set<String> _expandedDoctorIds = {};

  // Search Controller for Dentists (Phone, City/Location, Pincode, Name)
  final TextEditingController _doctorSearchController = TextEditingController();
  String _doctorSearchQuery = '';

  @override
  void initState() {
    super.initState();
    _refreshData();
  }

  @override
  void dispose() {
    _doctorSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadTrackingData() async {
    if (widget.patient.id.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _isLoadingTracking = false;
          _trackingError = null;
          _trackingData = null;
        });
      }
      return;
    }
    if (mounted) {
      setState(() {
        _isLoadingTracking = true;
        _trackingError = null;
      });
    }
    final res = await ApiService().fetchAdminPatientTracking(widget.patient.id);
    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _trackingData = res;
        _isLoadingTracking = false;
        _trackingError = null;
      });
    } else {
      setState(() {
        _isLoadingTracking = false;
        _trackingError = (res['message'] ?? 'Unable to load complete patient tracking details.').toString();
      });
    }
  }

  Future<void> _refreshData() async {
    setState(() => _isRefreshing = true);
    await Future.wait([
      _problemService.syncAllDataFromApi(),
      _loadTrackingData(),
    ]);
    if (mounted) {
      setState(() => _isRefreshing = false);
    }
  }

  String _formatDateTime(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final day = dt.day.toString().padLeft(2, '0');
    final month = months[dt.month - 1];
    final year = dt.year;
    final hour = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final minute = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$day $month $year, $hour:$minute $period';
  }

  void _handleAssignDirectly(DoctorModel doctor, PatientConsultationRequest? existingReq) async {
    final reqToAssign = existingReq ??
        PatientConsultationRequest(
          id: 'REQ-PAT-${widget.patient.id.isNotEmpty ? widget.patient.id : DateTime.now().millisecondsSinceEpoch}',
          patientId: widget.patient.id.isNotEmpty ? widget.patient.id : null,
          patientName: widget.patient.name.isNotEmpty ? widget.patient.name : 'Patient',
          patientPhone: widget.patient.phone.isNotEmpty ? widget.patient.phone : 'Not provided',
          problemCategory: 'General Consultation',
          problemDescription: 'Specialist medical consultation assigned by Administrator.',
          severity: 'Moderate',
          city: widget.patient.city,
          state: widget.patient.state,
          pincode: widget.patient.pincode,
          submittedAt: DateTime.now(),
        );

    final notesController = TextEditingController(text: 'Assigned for specialist medical consultation.');

    final shouldAssign = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: AppTheme.primaryBlue, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Assign ${doctor.name}?',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Assigning ${doctor.name} (${doctor.specialty}) to patient ${widget.patient.name.isNotEmpty ? widget.patient.name : "Patient"}.',
                  style: const TextStyle(fontSize: 13, color: Color(0xFF334155)),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('🏥 ${doctor.clinicName.isNotEmpty ? doctor.clinicName : "Independent Practice"}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(height: 2),
                      if (doctor.city.isNotEmpty || doctor.pincode.isNotEmpty) ...[
                        Text(
                          '📍 ${doctor.city.isNotEmpty ? doctor.city : "City not specified"}${doctor.pincode.isNotEmpty ? " • PIN: ${doctor.pincode}" : ""}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        const SizedBox(height: 2),
                      ],
                      Text('🗣️ Languages: ${doctor.languages.isNotEmpty ? doctor.languages.join(", ") : "Not specified"}', style: const TextStyle(fontSize: 11.5)),
                      if (doctor.phone.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text('📞 Mobile: ${doctor.phone}', style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Admin Clinical Guidance Notes:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 6),
                TextField(
                  controller: notesController,
                  maxLines: 2,
                  style: const TextStyle(color: Color(0xFF0F172A), fontSize: 13, fontWeight: FontWeight.w500),
                  cursorColor: AppTheme.primaryBlue,
                  decoration: InputDecoration(
                    hintText: 'Optional instructions for doctor...',
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.all(10),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('Confirm Assignment', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (shouldAssign == true) {
      final assignRes = await _problemService.assignDoctorToRequest(
        requestId: reqToAssign.id,
        doctor: doctor,
        adminNotes: notesController.text.trim(),
      );
      if (assignRes['success'] != true) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text((assignRes['message'] ?? 'Failed to assign doctor.').toString()),
              backgroundColor: const Color(0xFFFE3434),
            ),
          );
        }
        return;
      }
      if (widget.patient.id.isNotEmpty) {
        await _problemService.assignPatientToDoctor(
          patientId: widget.patient.id,
          dentistId: doctor.id,
          notes: notesController.text.trim(),
        );
      }
      await _loadTrackingData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('🎉 ${doctor.name} successfully assigned to ${widget.patient.name}!'),
            backgroundColor: const Color(0xFF012A58),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _problemService,
      builder: (context, _) {
        if (_problemService.isSubAdminMode &&
            !_problemService.isPatientAllowedForCurrentRole(widget.patient)) {
          return Scaffold(
            key: const Key('patient_details_district_denied'),
            backgroundColor: const Color(0xFFF8FAFC),
            appBar: AppBar(
              backgroundColor: Colors.white,
              elevation: 0.5,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppTheme.textDark, size: 18),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: const Text(
                'District Access Restricted',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
              ),
            ),
            body: Center(
              child: Container(
                margin: const EdgeInsets.all(24),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.gpp_bad_outlined, size: 44, color: Color(0xFFFE3434)),
                    const SizedBox(height: 12),
                    const Text(
                      'Access Denied for This Patient',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Coordinators can only view and manage patients whose verified registered district belongs to their assigned district jurisdiction.',
                      style: TextStyle(fontSize: 12.5, color: AppTheme.textMuted, height: 1.45),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text('Return to Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final latestReq = _problemService.getLatestRequestForPatient(widget.patient);
        final assignedDoctor = _problemService.getAssignedDoctorForPatient(widget.patient);
        final bool isAssigned = assignedDoctor != null;

        final String displayName = widget.patient.name.isNotEmpty
            ? widget.patient.name
            : (widget.patient.email.isNotEmpty ? widget.patient.email.split('@').first : 'Patient');

        final allDocs = _problemService.getDentistsForCurrentRole();

        // Categorize matching doctors
        final patientCity = widget.patient.city.trim().toLowerCase();
        final patientPin = widget.patient.pincode.trim();
        final patientLangs = widget.patient.languages.map((l) => l.trim().toLowerCase()).toList();

        final locationOrPinMatches = allDocs.where((d) {
          final docCity = d.city.trim().toLowerCase();
          final docPin = d.pincode.trim();
          final bool cityMatch = patientCity.isNotEmpty && docCity.isNotEmpty && (docCity.contains(patientCity) || patientCity.contains(docCity));
          final bool pinMatch = patientPin.isNotEmpty && docPin.isNotEmpty && docPin == patientPin;
          return cityMatch || pinMatch;
        }).toList();

        final languageMatches = allDocs.where((d) {
          return d.languages.any((l) => patientLangs.contains(l.trim().toLowerCase()));
        }).toList();

        // Apply Tab Filter
        List<DoctorModel> baseFilteredDoctors;
        if (_selectedDoctorFilterIndex == 1) {
          baseFilteredDoctors = locationOrPinMatches;
        } else if (_selectedDoctorFilterIndex == 2) {
          baseFilteredDoctors = languageMatches;
        } else {
          baseFilteredDoctors = allDocs;
        }

        // Apply Text Search Filter (phone, city/location, pincode, name, specialty, languages)
        List<DoctorModel> displayedDoctors;
        final cleanQuery = _doctorSearchQuery.trim().toLowerCase();
        if (cleanQuery.isEmpty) {
          displayedDoctors = baseFilteredDoctors;
        } else {
          displayedDoctors = allDocs.where((d) {
            final nameMatch = d.name.toLowerCase().contains(cleanQuery);
            final phoneMatch = d.phone.replaceAll(RegExp(r'[^0-9]'), '').contains(cleanQuery.replaceAll(RegExp(r'[^0-9]'), ''));
            final cityMatch = d.city.toLowerCase().contains(cleanQuery);
            final pinMatch = d.pincode.toLowerCase().contains(cleanQuery);
            final clinicMatch = d.clinicName.toLowerCase().contains(cleanQuery) || d.clinicAddress.toLowerCase().contains(cleanQuery);
            final specialtyMatch = d.specialty.toLowerCase().contains(cleanQuery);
            final languageMatch = d.languages.any((l) => l.toLowerCase().contains(cleanQuery));
            return nameMatch || phoneMatch || cityMatch || pinMatch || clinicMatch || specialtyMatch || languageMatch;
          }).toList();
        }

        final overviewMap = _trackingData?['overview'] is Map
            ? Map<String, dynamic>.from(_trackingData!['overview'])
            : <String, dynamic>{};
        final appointmentsList = _trackingData?['appointments'] is List
            ? List<dynamic>.from(_trackingData!['appointments'])
            : <dynamic>[];
        final referralsMap = _trackingData?['referrals'] is Map
            ? Map<String, dynamic>.from(_trackingData!['referrals'])
            : <String, dynamic>{};
        final sentReferrals = referralsMap['sent'] is List ? List<dynamic>.from(referralsMap['sent']) : <dynamic>[];
        final receivedReferrals = referralsMap['received'] is List ? List<dynamic>.from(referralsMap['received']) : <dynamic>[];
        final recordsList = _trackingData?['records'] is List
            ? List<dynamic>.from(_trackingData!['records'])
            : <dynamic>[];
        final consultationsMap = _trackingData?['consultations'] is Map
            ? Map<String, dynamic>.from(_trackingData!['consultations'])
            : <String, dynamic>{};
        final problemRequestsList = consultationsMap['problemRequests'] is List
            ? List<dynamic>.from(consultationsMap['problemRequests'])
            : <dynamic>[];
        final consultationRecordsList = consultationsMap['consultationRecords'] is List
            ? List<dynamic>.from(consultationsMap['consultationRecords'])
            : <dynamic>[];
        final assignmentHistoryList = _trackingData?['assignmentHistory'] is List
            ? List<dynamic>.from(_trackingData!['assignmentHistory'])
            : <dynamic>[];
        final timelineList = _trackingData?['timeline'] is List
            ? List<dynamic>.from(_trackingData!['timeline'])
            : <dynamic>[];
        final unavailableHistoricalInfo = _trackingData?['unavailableHistoricalInfo'] is List
            ? List<dynamic>.from(_trackingData!['unavailableHistoricalInfo'])
            : <dynamic>[];

        final String realPatientStatus = (() {
          final fromTracking = (overviewMap['status'] ?? '').toString().trim();
          if (fromTracking.isNotEmpty) return fromTracking;
          final fromProfile = widget.patient.trackingStatus.trim();
          if (fromProfile.isNotEmpty) return fromProfile;
          return isAssigned ? 'Assigned' : 'Registered';
        })();

        final String registrationDateDisplay = AdminPatientTrackingTabs.formatDateOnly(
          overviewMap['registrationDate'] ?? overviewMap['created_at'] ?? widget.patient.createdAt?.toIso8601String(),
        );
        final Map<String, dynamic>? latestActivityMap = overviewMap['latestActivity'] is Map
            ? Map<String, dynamic>.from(overviewMap['latestActivity'])
            : null;

        final totalReferralsCount = sentReferrals.length + receivedReferrals.length;
        final totalConsultationsCount = problemRequestsList.length + consultationRecordsList.length;

        return DefaultTabController(
          length: 7,
          child: Scaffold(
            backgroundColor: const Color(0xFFF8FAFC),
            appBar: AppBar(
              backgroundColor: Colors.white,
              elevation: 0.5,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppTheme.textDark, size: 18),
                onPressed: () => Navigator.of(context).pop(),
              ),
              title: Text(
                'Patient Tracking • $displayName',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                IconButton(
                  icon: _isRefreshing
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primaryBlue))
                      : const Icon(Icons.refresh_rounded, color: AppTheme.primaryBlue),
                  tooltip: 'Refresh Patient Tracking Data',
                  onPressed: _isRefreshing ? null : _refreshData,
                ),
                const SizedBox(width: 8),
              ],
              bottom: TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                labelColor: AppTheme.gsNavy,
                unselectedLabelColor: AppTheme.textMuted,
                indicatorColor: AppTheme.gsNavy,
                indicatorWeight: 2.5,
                labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12.5),
                tabs: [
                  const Tab(key: Key('patient_tracking_tab_overview'), text: 'Overview'),
                  Tab(key: const Key('patient_tracking_tab_appointments'), text: 'Appointments (${appointmentsList.length})'),
                  Tab(key: const Key('patient_tracking_tab_referrals'), text: 'Referrals ($totalReferralsCount)'),
                  Tab(key: const Key('patient_tracking_tab_records'), text: 'Records & Rx (${recordsList.length})'),
                  Tab(key: const Key('patient_tracking_tab_consultations'), text: 'Consultations ($totalConsultationsCount)'),
                  Tab(key: const Key('patient_tracking_tab_assignments'), text: 'Assignments (${assignmentHistoryList.length})'),
                  Tab(key: const Key('patient_tracking_tab_timeline'), text: 'Timeline (${timelineList.length})'),
                ],
              ),
            ),
            body: SafeArea(
              top: false,
              child: TabBarView(
                children: [
                  // TAB A: OVERVIEW
                  SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_trackingError != null) ...[
                          Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFECACA)),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.error_outline_rounded, color: Color(0xFFB91C1C), size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(_trackingError!, style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
                                ),
                                TextButton(
                                  onPressed: _loadTrackingData,
                                  child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        // 1. TOP PATIENT HEADER BANNER (REAL STATUS + REGISTRATION DATE)
                        _buildPatientHeaderCard(displayName, isAssigned, realPatientStatus, registrationDateDisplay),

                        const SizedBox(height: 12),

                        // 1A. LATEST ACTIVITY & TRACKING SUMMARY STRIP
                        _buildLatestActivitySummaryCard(
                          latestActivityMap,
                          registrationDateDisplay,
                          appointmentsList.length,
                          totalReferralsCount,
                          recordsList.length,
                          totalConsultationsCount,
                        ),

                        const SizedBox(height: 14),

                        // 1B. ASSIGNMENT INFORMATION & AUDIT TRAIL CARD
                        _buildAssignmentInfoCard(assignedDoctor, latestReq),

                        const SizedBox(height: 14),

                        // 2. CURRENTLY ASSIGNED DENTIST CARD (WITH VIEW DETAILS TOGGLE)
                        _buildAssignedDentistCard(isAssigned, assignedDoctor, latestReq),

                        const SizedBox(height: 14),

                        // 3. AVAILABLE & SEARCHABLE DENTISTS (BY PHONE, LOCATION, PINCODE & LANGUAGE)
                        _buildSearchableDentistsSection(allDocs, locationOrPinMatches, languageMatches, displayedDoctors, assignedDoctor, latestReq),

                        const SizedBox(height: 14),

                        // 4. COMPLETE PATIENT PROFILE CARD (WITH VIEW DETAILS TOGGLE)
                        _buildPatientProfileDetailsCard(realPatientStatus, registrationDateDisplay),

                        const SizedBox(height: 14),

                        // 5. PROBLEM & DENTAL COMPLAINT CARD (OVERFLOW SAFE)
                        _buildProblemComplaintCard(latestReq),

                        const SizedBox(height: 32),
                      ],
                    ),
                  ),

                  // TAB B: APPOINTMENTS
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildAppointmentsTab(appointmentsList),

                  // TAB C: REFERRALS
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildReferralsTab(sent: sentReferrals, received: receivedReferrals),

                  // TAB D: PRESCRIPTIONS & MEDICAL RECORDS
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildRecordsTab(context, recordsList),

                  // TAB E: CONSULTATION HISTORY
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildConsultationsTab(
                          problemRequests: problemRequestsList,
                          consultationRecords: consultationRecordsList,
                        ),

                  // TAB F: ASSIGNMENT HISTORY
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildAssignmentHistoryTab(
                          assignments: assignmentHistoryList,
                          onOpenFullDialog: widget.patient.id.isNotEmpty
                              ? () => GsHealthAssignmentTimelineDialog.show(
                                    context,
                                    patientId: widget.patient.id,
                                    patientName: displayName,
                                  )
                              : null,
                        ),

                  // TAB G: ACTIVITY TIMELINE
                  _isLoadingTracking && _trackingData == null
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.gsNavy))
                      : AdminPatientTrackingTabs.buildActivityTimelineTab(
                          timeline: timelineList,
                          unavailableHistoricalInfo: unavailableHistoricalInfo,
                        ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLatestActivitySummaryCard(
    Map<String, dynamic>? latestActivity,
    String registrationDateDisplay,
    int apptCount,
    int refCount,
    int recCount,
    int consultCount,
  ) {
    final latestTitle = latestActivity != null ? (latestActivity['title'] ?? '').toString().trim() : '';
    final latestTs = latestActivity != null ? AdminPatientTrackingTabs.formatDateTime(latestActivity['timestamp']) : '';

    return Container(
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
              const Icon(Icons.timeline_rounded, size: 17, color: AppTheme.gsNavy),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Tracking Snapshot & Latest Activity',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                'Registered: $registrationDateDisplay',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _summaryCountChip('Appointments', apptCount, Icons.calendar_today_outlined),
              _summaryCountChip('Referrals', refCount, Icons.share_outlined),
              _summaryCountChip('Records & Rx', recCount, Icons.folder_outlined),
              _summaryCountChip('Consultations', consultCount, Icons.medical_information_outlined),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              latestTitle.isNotEmpty
                  ? 'Latest Activity: $latestTitle ($latestTs)'
                  : (_isLoadingTracking ? 'Loading latest patient activity...' : 'No recorded activity beyond registration.'),
              style: const TextStyle(fontSize: 12, color: AppTheme.textDark, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryCountChip(String label, int count, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.gsNavy),
          const SizedBox(width: 5),
          Text('$label: $count', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy)),
        ],
      ),
    );
  }

  // ==========================================
  // CARD 1: PATIENT HEADER OVERVIEW
  // ==========================================
  Widget _buildPatientHeaderCard(String displayName, bool isAssigned, String realPatientStatus, String registrationDateDisplay) {
    final statusBadgeColors = AdminPatientTrackingTabs.statusColors(realPatientStatus);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: const Color(0x14012A58),
            backgroundImage: widget.patient.photoBytes != null ? MemoryImage(widget.patient.photoBytes!) : null,
            child: widget.patient.photoBytes == null
                ? Text(
                    displayName.isNotEmpty ? displayName[0].toUpperCase() : 'P',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                  )
                : null,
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
                        displayName,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      key: const Key('patient_details_real_status_badge'),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: statusBadgeColors.bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        realPatientStatus,
                        style: TextStyle(color: statusBadgeColors.fg, fontSize: 10.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                if (widget.patient.id.isNotEmpty)
                  Text(
                    'Patient ID: ${widget.patient.id} • Reg: $registrationDateDisplay',
                    style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                    overflow: TextOverflow.ellipsis,
                  ),
                const SizedBox(height: 3),
                if (widget.patient.phone.isNotEmpty)
                  Row(
                    children: [
                      const Icon(Icons.phone_android_rounded, size: 13, color: AppTheme.textMuted),
                      const SizedBox(width: 4),
                      Expanded(
                        child: SingleLinePhoneText(
                          widget.patient.phone,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                        ),
                      ),
                    ],
                  ),
                if (widget.patient.email.isNotEmpty && widget.patient.email != '--')
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      children: [
                        const Icon(Icons.alternate_email_rounded, size: 12, color: AppTheme.textMuted),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            widget.patient.email,
                            style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: isAssigned ? const Color(0x14012A58) : const Color(0x14FE3434),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isAssigned ? const Color(0x40012A58) : const Color(0x40FE3434),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isAssigned ? Icons.check_circle_rounded : Icons.pending_rounded,
                            size: 12,
                            color: isAssigned ? const Color(0xFF012A58) : const Color(0xFFFE3434),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isAssigned ? 'Assigned' : 'Not Assigned',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: isAssigned ? const Color(0xFF012A58) : const Color(0xFFFE3434),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.patient.city.isNotEmpty && widget.patient.city != '--')
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0x14012A58),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.location_on_outlined, size: 11, color: AppTheme.primaryBlue),
                            const SizedBox(width: 3),
                            Text(
                              '${widget.patient.city}${widget.patient.pincode.isNotEmpty && widget.patient.pincode != "--" ? " • PIN: ${widget.patient.pincode}" : ""}',
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppTheme.primaryBlue),
                            ),
                          ],
                        ),
                      ),
                    if (widget.patient.languages.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: const Color(0x14FE3434),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.translate_rounded, size: 11, color: Color(0xFFFE3434)),
                            const SizedBox(width: 3),
                            Text(
                              widget.patient.languages.join(', '),
                              style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFFFE3434)),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // CARD 1B: ASSIGNMENT INFORMATION & AUDIT TRAIL
  // ==========================================
  Widget _buildAssignmentInfoCard(DoctorModel? assignedDoctor, PatientConsultationRequest? latestReq) {
    final patientId = widget.patient.id.isNotEmpty ? widget.patient.id : 'PAT-DIRECT';
    final district = (widget.patient.district ?? '').isNotEmpty
        ? widget.patient.district!
        : (widget.patient.city.isNotEmpty ? widget.patient.city : 'Pending Identification');
    final isDistrictIdentified = (widget.patient.district ?? '').isNotEmpty || widget.patient.city.isNotEmpty;

    // Search assignment history for this patient
    final historyList = _problemService.assignmentHistory.where((h) =>
        (h['patient_id'] ?? '').toString() == patientId ||
        (h['patient_name'] ?? '').toString().toLowerCase() == widget.patient.name.toLowerCase()).toList();

    final latestAssignment = historyList.isNotEmpty ? historyList.first : null;
    final source = latestAssignment != null
        ? (latestAssignment['assignment_source'] ?? 'MAIN_ADMIN_ASSIGNMENT').toString()
        : (assignedDoctor != null ? 'MAIN_ADMIN_ASSIGNMENT' : 'None');
    final assignedBy = latestAssignment != null
        ? (latestAssignment['assigned_by_name'] ?? 'Administrator').toString()
        : 'Administrator';
    final status = latestAssignment != null
        ? (latestAssignment['status'] ?? (assignedDoctor != null ? 'ACTIVE' : 'PENDING')).toString()
        : (assignedDoctor != null ? 'ACTIVE' : 'Awaiting Assignment');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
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
                child: const Icon(Icons.assignment_ind_rounded, color: Color(0xFF012A58), size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Assignment Information',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Tooltip(
                message: 'Assignment History',
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.history_rounded, size: 14),
                  label: const Text('History', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF012A58),
                    side: const BorderSide(color: Color(0xFF012A58)),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () {
                    GsHealthAssignmentTimelineDialog.show(
                      context,
                      patientId: patientId,
                      patientName: widget.patient.name.isNotEmpty ? widget.patient.name : 'Patient',
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),
          _buildAssignmentRow('Patient ID:', patientId),
          _buildAssignmentRow(
            'District:',
            district,
            badge: isDistrictIdentified ? 'Verified' : 'PENDING_ADMIN_REVIEW',
            badgeColor: isDistrictIdentified ? const Color(0xFF15803D) : const Color(0xFFDC2626),
          ),
          _buildAssignmentRow(
            'Assigned Doctor:',
            assignedDoctor != null ? '${assignedDoctor.name} (${assignedDoctor.specialty})' : 'Not yet assigned',
          ),
          _buildAssignmentRow('Assignment Source:', _formatAssignmentSource(source)),
          _buildAssignmentRow('Assigned By:', assignedDoctor != null ? assignedBy : '—'),
          _buildAssignmentRow(
            'Status:',
            status,
            badge: status,
            badgeColor: status == 'ACTIVE' ? const Color(0xFF15803D) : const Color(0xFFB45309),
          ),
        ],
      ),
    );
  }

  Widget _buildAssignmentRow(String label, String value, {String? badge, Color? badgeColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
            ),
          ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    value,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (badgeColor ?? const Color(0xFF012A58)).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        color: badgeColor ?? const Color(0xFF012A58),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatAssignmentSource(String s) {
    if (s == 'PATIENT_DIRECT_BOOKING') return 'Direct Patient Booking';
    if (s == 'SUB_ADMIN_ASSIGNMENT') return 'Coordinator Assignment';
    if (s == 'MAIN_ADMIN_ASSIGNMENT') return 'Main Admin Assignment';
    return s;
  }
  Widget _buildAssignedDentistCard(bool isAssigned, DoctorModel? doc, PatientConsultationRequest? req) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isAssigned ? const Color(0x40012A58) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.medical_services_rounded,
                size: 17,
                color: isAssigned ? AppTheme.primaryBlue : AppTheme.textMuted,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Currently Assigned Doctor',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                decoration: BoxDecoration(
                  color: isAssigned ? const Color(0x14012A58) : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isAssigned ? 'Assigned' : 'Not Assigned',
                  style: TextStyle(
                    color: isAssigned ? const Color(0xFF012A58) : const Color(0xFF64748B),
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (isAssigned && doc != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.1),
                  backgroundImage: doc.photoBytes != null ? MemoryImage(doc.photoBytes!) : null,
                  child: doc.photoBytes == null
                      ? Text(
                          doc.name.isNotEmpty ? doc.name.replaceAll('Dr. ', '').trim()[0].toUpperCase() : 'D',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        doc.name,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        doc.specialty,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.primaryBlue),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '🏥 ${doc.clinicName.isNotEmpty ? doc.clinicName : "Independent Practice"}',
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF334155), fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (doc.city.isNotEmpty || doc.pincode.isNotEmpty)
                        Text(
                          '📍 ${doc.city.isNotEmpty ? doc.city : "City not specified"}${doc.pincode.isNotEmpty ? " • PIN: ${doc.pincode}" : ""}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                        ),
                    ],
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),

            // Toggle View / Hide Complete Details
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                InkWell(
                  onTap: () => setState(() => _isAssignedDentistDetailsExpanded = !_isAssignedDentistDetailsExpanded),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: const Color(0x14012A58),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0x40012A58)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _isAssignedDentistDetailsExpanded ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                          size: 13,
                          color: AppTheme.primaryBlue,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          _isAssignedDentistDetailsExpanded ? 'Hide Details' : 'View Details',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          _isAssignedDentistDetailsExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                          size: 14,
                          color: AppTheme.primaryBlue,
                        ),
                      ],
                    ),
                  ),
                ),
                if (!_problemService.isSubAdminMode ||
                    _problemService.hasPermission(AppPermissions.assignmentCreate))
                  TextButton.icon(
                    icon: const Icon(Icons.swap_horiz_rounded, size: 14, color: AppTheme.primaryBlue),
                    label: const Text('Reassign', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue)),
                    onPressed: () => _handleAssignDirectly(doc, req),
                  ),
              ],
            ),

            if (_isAssignedDentistDetailsExpanded) ...[
              const SizedBox(height: 10),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 10),

              _buildDetailRow(Icons.school_outlined, 'Qualification', doc.qualification),
              _buildDetailRow(Icons.timeline_rounded, 'Experience', '${doc.experienceYears} Years Experience'),
              _buildDetailRow(Icons.local_hospital_rounded, 'Clinic Name', doc.clinicName),
              if (doc.clinicAddress.isNotEmpty)
                _buildDetailRow(Icons.location_on_rounded, 'Clinic Address', doc.clinicAddress),
              if (doc.city.isNotEmpty || doc.pincode.isNotEmpty)
                _buildDetailRow(Icons.location_city_rounded, 'City / Location', '${doc.city.isNotEmpty ? doc.city : "City not specified"}${doc.pincode.isNotEmpty ? " • PIN: ${doc.pincode}" : ""}'),
              if (doc.phone.isNotEmpty)
                _buildDetailRow(Icons.phone_rounded, 'Mobile Number', doc.phone, isPhone: true),
              if (doc.email.isNotEmpty)
                _buildDetailRow(Icons.email_outlined, 'Email Address', doc.email),
              _buildDetailRow(
                Icons.translate_rounded,
                'Languages Known',
                doc.languages.isNotEmpty ? doc.languages.join(', ') : 'Not specified',
              ),
              _buildDetailRow(Icons.event_available_rounded, 'Availability Status', doc.status),
              _buildDetailRow(Icons.verified_user_rounded, 'Doctor Status', doc.verificationStatus),
              if (req?.submittedAt != null)
                _buildDetailRow(
                  Icons.calendar_today_rounded,
                  'Assignment Date',
                  _formatDateTime(req!.submittedAt),
                ),
              if (req?.cleanAdminGuidance != null && req!.cleanAdminGuidance!.trim().isNotEmpty)
                _buildDetailRow(Icons.notes_rounded, 'Admin Guidance', req.cleanAdminGuidance!.trim()),
            ],
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Column(
                children: [
                  Icon(Icons.person_off_outlined, size: 30, color: Color(0xFF94A3B8)),
                  SizedBox(height: 6),
                  Text(
                    'No Doctor Currently Assigned',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark),
                  ),
                  SizedBox(height: 3),
                  Text(
                    'Search or select a matching doctor from the list below to assign.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // =========================================================================
  // CARD 3: SEARCHABLE AVAILABLE DENTISTS (PHONE, CITY/LOCATION, PINCODE)
  // =========================================================================
  Widget _buildSearchableDentistsSection(
    List<DoctorModel> allDocs,
    List<DoctorModel> locationMatches,
    List<DoctorModel> languageMatches,
    List<DoctorModel> displayedDoctors,
    DoctorModel? assignedDoctor,
    PatientConsultationRequest? req,
  ) {
    final patientCity = widget.patient.city.trim().toLowerCase();
    final patientPin = widget.patient.pincode.trim();
    final patientLangs = widget.patient.languages.map((l) => l.trim().toLowerCase()).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.people_alt_rounded, size: 18, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Search & Available Doctors Directory',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0x14012A58),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${displayedDoctors.length} found',
                  style: const TextStyle(color: AppTheme.primaryBlue, fontSize: 10.5, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // 🔍 INTERACTIVE LIVE SEARCH BAR (PHONE, CITY, PINCODE, NAME)
          TextField(
            controller: _doctorSearchController,
            onChanged: (val) => setState(() => _doctorSearchQuery = val),
            style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark, fontWeight: FontWeight.w500),
            cursorColor: AppTheme.primaryBlue,
            decoration: InputDecoration(
              hintText: 'Search by phone, city/location, pincode, doctor name...',
              hintStyle: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
              prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.primaryBlue),
              suffixIcon: _doctorSearchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded, size: 16, color: AppTheme.textMuted),
                      onPressed: () {
                        _doctorSearchController.clear();
                        setState(() => _doctorSearchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: const Color(0xFFF8FAFC),
              contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppTheme.primaryBlue, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildFilterChip(0, 'All Platform Doctors (${allDocs.length})'),
                const SizedBox(width: 6),
                _buildFilterChip(1, '📍 Location & PIN Matches (${locationMatches.length})'),
                const SizedBox(width: 6),
                _buildFilterChip(2, '🗣️ Language Matches (${languageMatches.length})'),
              ],
            ),
          ),
          const SizedBox(height: 12),

          if (displayedDoctors.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  const Icon(Icons.search_off_rounded, size: 32, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 6),
                  Text(
                    _doctorSearchQuery.isNotEmpty
                        ? 'No doctors found matching "$_doctorSearchQuery"'
                        : 'No doctors match this filter.',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 2),
                  TextButton(
                    onPressed: () {
                      _doctorSearchController.clear();
                      setState(() {
                        _doctorSearchQuery = '';
                        _selectedDoctorFilterIndex = 0;
                      });
                    },
                    child: const Text('Show All Available Doctors', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: displayedDoctors.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final doc = displayedDoctors[index];
                final String docKey = doc.id.isNotEmpty ? doc.id : doc.name;
                final bool isExpanded = _expandedDoctorIds.contains(docKey);
                final bool isCurrentlyAssignedToThisDoc = assignedDoctor != null && (assignedDoctor.id == doc.id || assignedDoctor.userId == doc.id || assignedDoctor.name == doc.name);

                final bool isSamePin = patientPin.isNotEmpty && doc.pincode.isNotEmpty && doc.pincode == patientPin;
                final bool isSameCity = patientCity.isNotEmpty && doc.city.isNotEmpty && doc.city.toLowerCase().contains(patientCity);
                final matchingLanguages = doc.languages.where((l) => patientLangs.contains(l.toLowerCase())).toList();

                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isCurrentlyAssignedToThisDoc ? const Color(0x14012A58) : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isCurrentlyAssignedToThisDoc ? const Color(0x40012A58) : const Color(0xFFE2E8F0),
                      width: isCurrentlyAssignedToThisDoc ? 1.5 : 1,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Header: Doctor Name, Specialty, Experience, and Action Button
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: AppTheme.primaryBlue.withValues(alpha: 0.1),
                            backgroundImage: doc.photoBytes != null ? MemoryImage(doc.photoBytes!) : null,
                            child: doc.photoBytes == null
                                ? Text(
                                    doc.name.isNotEmpty ? doc.name.replaceAll('Dr. ', '').trim()[0].toUpperCase() : 'D',
                                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                                  )
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  doc.name,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  '${doc.specialty} • ${doc.qualification}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.primaryBlue),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  '${doc.reviewCount > 0 && doc.rating > 0 ? '⭐ ${doc.rating.toStringAsFixed(1)} • ' : ''}${doc.experienceYears} Yrs Exp',
                                  style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isCurrentlyAssignedToThisDoc)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0x14012A58),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0x40012A58)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.check_circle_rounded, size: 12, color: Color(0xFF012A58)),
                                  SizedBox(width: 3),
                                  Text('Assigned', style: TextStyle(color: Color(0xFF012A58), fontSize: 10.5, fontWeight: FontWeight.bold)),
                                ],
                              ),
                            )
                          else if (!_problemService.isSubAdminMode ||
                              _problemService.hasPermission(AppPermissions.assignmentCreate))
                            ElevatedButton.icon(
                              icon: const Icon(Icons.person_add_alt_1_rounded, size: 13),
                              label: Text(assignedDoctor != null ? 'Reassign' : 'Assign', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryBlue,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                elevation: 0,
                                visualDensity: VisualDensity.compact,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                              onPressed: () => _handleAssignDirectly(doc, req),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Location, Clinic, and Contact Details (Always Visible in Compact Mode)
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.local_hospital_outlined, size: 12, color: AppTheme.textMuted),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    '${doc.clinicName.isNotEmpty ? doc.clinicName : "GS HEALTH Care Clinic"}${doc.clinicAddress.isNotEmpty ? " • ${doc.clinicAddress}" : ""}',
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                const Icon(Icons.location_on_outlined, size: 12, color: AppTheme.textMuted),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'City: ${doc.city.isNotEmpty ? doc.city : "Not specified"}${doc.pincode.isNotEmpty ? " • Pincode: ${doc.pincode}" : ""}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                const Icon(Icons.translate_rounded, size: 12, color: AppTheme.textMuted),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Languages: ${doc.languages.isNotEmpty ? doc.languages.join(", ") : "English, Telugu, Hindi"}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF475569)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            if (doc.phone.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  const Icon(Icons.phone_rounded, size: 12, color: AppTheme.textMuted),
                                  const SizedBox(width: 4),
                                  Text('Mobile: ${doc.phone}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                                  if (doc.email.isNotEmpty) ...[
                                    const SizedBox(width: 10),
                                    const Icon(Icons.email_outlined, size: 12, color: AppTheme.textMuted),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text('Email: ${doc.email}', style: const TextStyle(fontSize: 11, color: Color(0xFF475569)), overflow: TextOverflow.ellipsis),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),

                      // Match Badges and View Details Toggle Button
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 4,
                              children: [
                                if (isSamePin)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: const Color(0x14012A58), borderRadius: BorderRadius.circular(4)),
                                    child: const Text('✓ Same PIN', style: TextStyle(color: Color(0xFF012A58), fontSize: 9.5, fontWeight: FontWeight.bold)),
                                  ),
                                if (isSameCity)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: const Color(0x14012A58), borderRadius: BorderRadius.circular(4)),
                                    child: const Text('✓ Same City', style: TextStyle(color: AppTheme.primaryBlue, fontSize: 9.5, fontWeight: FontWeight.bold)),
                                  ),
                                if (matchingLanguages.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(color: const Color(0x14FE3434), borderRadius: BorderRadius.circular(4)),
                                    child: Text('✓ ${matchingLanguages.join(", ")}', style: const TextStyle(color: Color(0xFFFE3434), fontSize: 9.5, fontWeight: FontWeight.bold)),
                                  ),
                              ],
                            ),
                          ),
                          InkWell(
                            onTap: () {
                              setState(() {
                                if (isExpanded) {
                                  _expandedDoctorIds.remove(docKey);
                                } else {
                                  _expandedDoctorIds.add(docKey);
                                }
                              });
                            },
                            borderRadius: BorderRadius.circular(6),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    isExpanded ? 'Hide Details' : 'View Details',
                                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                                  ),
                                  const SizedBox(width: 2),
                                  Icon(
                                    isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                                    size: 13,
                                    color: AppTheme.primaryBlue,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),

                      // EXPANDED DENTIST DETAILS SECTION
                      if (isExpanded) ...[
                        const SizedBox(height: 8),
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                        const SizedBox(height: 8),
                        _buildDetailRow(Icons.school_outlined, 'Qualification', doc.qualification),
                        _buildDetailRow(Icons.timeline_rounded, 'Experience', '${doc.experienceYears} Years in Clinical Practice'),
                        if (doc.clinicAddress.isNotEmpty)
                          _buildDetailRow(Icons.location_city_rounded, 'Clinic Address', doc.clinicAddress),
                        _buildDetailRow(Icons.event_available_rounded, 'Availability', doc.status),
                        _buildDetailRow(Icons.verified_user_rounded, 'Verification Status', doc.verificationStatus),
                        if (doc.nextAvailableSlots.isNotEmpty)
                          _buildDetailRow(Icons.schedule_rounded, 'Next Slots', doc.nextAvailableSlots.join(', ')),
                      ],
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(int index, String label) {
    final isSelected = _selectedDoctorFilterIndex == index;
    return ChoiceChip(
      label: Text(label, style: TextStyle(fontSize: 11, fontWeight: isSelected ? FontWeight.bold : FontWeight.w500, color: isSelected ? Colors.white : const Color(0xFF334155))),
      selected: isSelected,
      selectedColor: AppTheme.primaryBlue,
      backgroundColor: const Color(0xFFF1F5F9),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      onSelected: (_) => setState(() => _selectedDoctorFilterIndex = index),
    );
  }

  // ==========================================
  // CARD 4: COMPLETE PATIENT PROFILE CARD
  // ==========================================
  Widget _buildPatientProfileDetailsCard(String realPatientStatus, String registrationDateDisplay) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.badge_outlined, size: 17, color: AppTheme.primaryBlue),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Patient Profile Information',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              InkWell(
                onTap: () => setState(() => _isPatientDetailsExpanded = !_isPatientDetailsExpanded),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: const Color(0x14012A58),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isPatientDetailsExpanded ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        size: 12,
                        color: AppTheme.primaryBlue,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _isPatientDetailsExpanded ? 'Hide Details' : 'View Details',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        _isPatientDetailsExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                        size: 13,
                        color: AppTheme.primaryBlue,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),

          // Primary Summary Fields (Always Visible)
          _buildDetailRow(Icons.person_outline_rounded, 'Full Name', widget.patient.name.isNotEmpty ? widget.patient.name : 'Patient'),
          _buildDetailRow(Icons.phone_android_rounded, 'Mobile Number', widget.patient.phone.isNotEmpty ? widget.patient.phone : 'Not provided', isPhone: true),
          _buildDetailRow(Icons.location_city_rounded, 'City / Location', '${widget.patient.city.isNotEmpty && widget.patient.city != "--" ? widget.patient.city : "Not provided"}${widget.patient.pincode.isNotEmpty && widget.patient.pincode != "--" ? " • PIN: ${widget.patient.pincode}" : ""}'),

          // Complete Details (When Clicked "View Details")
          if (_isPatientDetailsExpanded) ...[
            _buildDetailRow(Icons.email_outlined, 'Email Address', widget.patient.email.isNotEmpty && widget.patient.email != '--' ? widget.patient.email : 'Not provided'),
            _buildDetailRow(Icons.cake_outlined, 'Age', widget.patient.age.isNotEmpty ? '${widget.patient.age} years' : 'Not specified'),
            _buildDetailRow(Icons.wc_rounded, 'Gender', widget.patient.gender.isNotEmpty ? widget.patient.gender : 'Not specified'),
            _buildDetailRow(Icons.bloodtype_outlined, 'Blood Group', widget.patient.bloodGroup.isNotEmpty ? widget.patient.bloodGroup : 'Not specified'),
            if (widget.patient.address.isNotEmpty)
              _buildDetailRow(Icons.home_outlined, 'Full Address', widget.patient.address),
            _buildDetailRow(
              Icons.translate_rounded,
              'Languages Preferred',
              widget.patient.languages.isNotEmpty ? widget.patient.languages.join(', ') : PatientProfile.languageNotProvidedLabel,
            ),
            _buildDetailRow(Icons.event_available_rounded, 'Registration Date', registrationDateDisplay),
            if (widget.patient.emergencyContact.isNotEmpty)
              _buildDetailRow(Icons.contact_phone_outlined, 'Emergency Contact', widget.patient.emergencyContact, isPhone: true),
            _buildDetailRow(Icons.check_circle_outline_rounded, 'Patient Status', realPatientStatus),
          ],
        ],
      ),
    );
  }

  // ==========================================
  // CARD 5: PROBLEM & DENTAL COMPLAINT CARD
  // ==========================================
  Widget _buildProblemComplaintCard(PatientConsultationRequest? req) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.healing_rounded, size: 17, color: Color(0xFFFE3434)),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Reported Problem / Health Concern',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              if (req != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: const Color(0x14FE3434),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    req.severity.isNotEmpty ? req.severity : 'Reported',
                    style: const TextStyle(color: Color(0xFFFE3434), fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 10),

          if (req != null) ...[
            _buildDetailRow(Icons.category_rounded, 'Problem Category', req.problemCategory.isNotEmpty ? req.problemCategory : 'General Medical Consultation'),
            _buildDetailRow(Icons.description_outlined, 'Problem Description', req.problemDescription.isNotEmpty ? req.problemDescription : 'Regular consultation requested.'),
            if (req.symptoms.isNotEmpty)
              _buildDetailRow(Icons.sick_outlined, 'Symptoms', req.symptoms),
            _buildDetailRow(Icons.calendar_today_outlined, 'Submission Date', _formatDateTime(req.submittedAt)),
            _buildDetailRow(Icons.info_outline_rounded, 'Request Status', req.status),
          ] else ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 16, color: AppTheme.textMuted),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'No open problem reports logged for this patient. Patient is currently registered in active directory.',
                      style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // Helper widget for clean field rows with strict text wrap safety
  Widget _buildDetailRow(IconData icon, String label, String value, {bool isPhone = false}) {
    final displayVal = value.isNotEmpty ? value : 'Not provided';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: isPhone ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: AppTheme.textMuted),
          const SizedBox(width: 8),
          SizedBox(
            width: 125,
            child: Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: isPhone && SingleLinePhoneText.looksLikePhoneNumber(displayVal)
                ? SingleLinePhoneText(
                    displayVal,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                  )
                : Text(
                    displayVal,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 3,
                  ),
          ),
        ],
      ),
    );
  }
}
