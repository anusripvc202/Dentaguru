import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';

/// GS HEALTH — Admin Complete Data Export Panel (Excel, CSV, PDF)
///
/// Main-Admin-only export workspace with category selection, date-range or
/// "All Dates" toggle, status/doctor/clinic filters, live record count preview,
/// duplicate-download prevention, and cross-platform file saving.
class AdminDataExportPanel extends StatefulWidget {
  final PatientProblemService problemService;

  @visibleForTesting
  final Future<bool> Function({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  })? onSaveFileOverride;

  const AdminDataExportPanel({
    super.key,
    required this.problemService,
    this.onSaveFileOverride,
  });

  @override
  State<AdminDataExportPanel> createState() => _AdminDataExportPanelState();
}

class _AdminDataExportPanelState extends State<AdminDataExportPanel> {
  static const List<({String key, String label, IconData icon})> _categories = [
    (key: 'patients', label: 'Patients', icon: Icons.people_outline_rounded),
    (key: 'doctors', label: 'Doctors', icon: Icons.medical_services_outlined),
    (key: 'clinics', label: 'Clinics', icon: Icons.local_hospital_outlined),
    (key: 'referrals', label: 'Referrals', icon: Icons.group_add_outlined),
    (key: 'appointments', label: 'Appointments', icon: Icons.calendar_month_outlined),
    (key: 'consultations_visits', label: 'Consultations / Visits', icon: Icons.verified_outlined),
    (key: 'sub_admins', label: 'Sub-Admins', icon: Icons.supervisor_account_outlined),
    (key: 'problem_requests', label: 'Symptom Requests', icon: Icons.inbox_outlined),
    (key: 'assignment_audit', label: 'Assignments & Audit', icon: Icons.assignment_ind_outlined),
  ];

  static const Map<String, List<String>> _statusOptionsByCategory = {
    'patients': ['All', 'ACTIVE', 'INACTIVE', 'Registered', 'In Treatment', 'Appointment Pending', 'Pending Review', 'Assigned', 'Completed'],
    'doctors': ['All', 'APPROVED', 'PENDING_VERIFICATION', 'REJECTED', 'ACTIVE', 'INACTIVE', 'Available'],
    'clinics': ['All', 'APPROVED', 'PENDING_VERIFICATION', 'REJECTED', 'ACTIVE', 'INACTIVE'],
    'referrals': ['All', 'Pending', 'Accepted', 'Contacted', 'Completed', 'Rejected'],
    'appointments': ['All', 'PENDING', 'CONFIRMED', 'IN_PROGRESS', 'COMPLETED', 'CANCELLED', 'NO_SHOW', 'RESCHEDULED'],
    'consultations_visits': ['All', 'Completed Visit', 'In-Progress Visit', 'Consultation Record'],
    'sub_admins': ['All', 'ACTIVE', 'INACTIVE'],
    'problem_requests': ['All', 'PENDING_ADMIN_REVIEW', 'SUBMITTED', 'DENTIST_ASSIGNED', 'DENTIST_ACCEPTED', 'COMPLETED', 'CLOSED', 'CANCELLED'],
    'assignment_audit': ['All', 'ASSIGNED', 'DENTIST_ACCEPTED', 'REASSIGNED', 'DECLINED', 'COMPLETED'],
  };

  List<String> _statusOptionsForCategory(String category) {
    return _statusOptionsByCategory[category] ?? const ['All', 'ACTIVE', 'PENDING', 'COMPLETED'];
  }

  String _selectedCategory = 'patients';
  bool _allDates = true;
  DateTime? _fromDate;
  DateTime? _toDate;
  String _selectedStatus = 'All';
  int _statusFieldGen = 0;
  String _selectedDoctorId = 'All';
  String _selectedClinicId = 'All';

  bool _isLoadingPreview = true;
  String? _downloadingFormat; // 'xlsx' | 'csv' | 'pdf' | null (prevents duplicate downloads)
  String? _errorMessage;
  String? _successMessage;

  int _matchingRecords = 0;
  String _categoryDescription = '';
  List<Map<String, String>> _doctorOptions = const [];
  List<Map<String, String>> _clinicOptions = const [];
  List<String> _columnLabels = const [];

  @override
  void initState() {
    super.initState();
    _seedFallbackFilterOptions();
    _loadPreview();
  }

  void _seedFallbackFilterOptions() {
    _doctorOptions = widget.problemService.allDoctors
        .where((d) => d.id.trim().isNotEmpty)
        .map((d) => {'id': d.id.trim(), 'name': d.name.trim()})
        .toList();
    _clinicOptions = widget.problemService.allClinics
        .where((c) => c.id.trim().isNotEmpty)
        .map((c) => {'id': c.id.trim(), 'name': c.clinicName.trim()})
        .toList();
  }

  String _formatYmd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  String? get _effectiveFromDate => (!_allDates && _fromDate != null) ? _formatYmd(_fromDate!) : null;
  String? get _effectiveToDate => (!_allDates && _toDate != null) ? _formatYmd(_toDate!) : null;

  Future<void> _loadPreview() async {
    setState(() {
      _isLoadingPreview = true;
      _errorMessage = null;
    });
    final res = await ApiService().fetchAdminDataExportPreview(
      category: _selectedCategory,
      fromDate: _effectiveFromDate,
      toDate: _effectiveToDate,
      status: _selectedStatus,
      doctorId: _selectedDoctorId,
      clinicId: _selectedClinicId,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      final filterOptions = res['filterOptions'] is Map
          ? Map<String, dynamic>.from(res['filterOptions'] as Map)
          : <String, dynamic>{};
      final rawDocs = filterOptions['doctors'] is List ? filterOptions['doctors'] as List : const [];
      final rawClinics = filterOptions['clinics'] is List ? filterOptions['clinics'] as List : const [];
      final rawCols = res['columns'] is List ? res['columns'] as List : const [];

      setState(() {
        _matchingRecords = (res['totalRecords'] as num?)?.toInt() ?? 0;
        _categoryDescription = (res['description'] ?? '').toString();
        _columnLabels = rawCols
            .whereType<Map>()
            .map((c) => (c['label'] ?? c['key'] ?? '').toString())
            .where((l) => l.isNotEmpty)
            .toList();
        if (rawDocs.isNotEmpty) {
          _doctorOptions = rawDocs
              .whereType<Map>()
              .map((d) => {'id': (d['id'] ?? '').toString(), 'name': (d['name'] ?? '').toString()})
              .where((d) => d['id']!.isNotEmpty)
              .toList();
        }
        if (rawClinics.isNotEmpty) {
          _clinicOptions = rawClinics
              .whereType<Map>()
              .map((c) => {'id': (c['id'] ?? '').toString(), 'name': (c['name'] ?? '').toString()})
              .where((c) => c['id']!.isNotEmpty)
              .toList();
        }
        if (_selectedDoctorId != 'All' && !_doctorOptions.any((d) => d['id'] == _selectedDoctorId)) {
          _selectedDoctorId = 'All';
        }
        if (_selectedClinicId != 'All' && !_clinicOptions.any((c) => c['id'] == _selectedClinicId)) {
          _selectedClinicId = 'All';
        }
        _isLoadingPreview = false;
      });
    } else {
      setState(() {
        _isLoadingPreview = false;
        _errorMessage = (res['message'] ?? 'Unable to calculate export preview.').toString();
      });
    }
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final now = DateTime.now();
    final initial = (isFrom ? _fromDate : _toDate) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _allDates = false;
      if (isFrom) {
        _fromDate = picked;
        if (_toDate != null && _toDate!.isBefore(picked)) {
          _toDate = picked;
        }
      } else {
        _toDate = picked;
        if (_fromDate != null && _fromDate!.isAfter(picked)) {
          _fromDate = picked;
        }
      }
    });
    await _loadPreview();
  }

  void _resetFilters() {
    setState(() {
      _allDates = true;
      _fromDate = null;
      _toDate = null;
      _selectedStatus = 'All';
      _statusFieldGen++;
      _selectedDoctorId = 'All';
      _selectedClinicId = 'All';
      _successMessage = null;
      _errorMessage = null;
    });
    _loadPreview();
  }

  Future<void> _triggerDownload(String format) async {
    if (_downloadingFormat != null) return; // Prevent duplicate concurrent downloads

    if (!_allDates && _fromDate != null && _toDate != null && _fromDate!.isAfter(_toDate!)) {
      setState(() => _errorMessage = 'From Date cannot be later than To Date.');
      return;
    }

    setState(() {
      _downloadingFormat = format;
      _errorMessage = null;
      _successMessage = null;
    });

    try {
      final res = await ApiService().downloadAdminDataExport(
        category: _selectedCategory,
        format: format,
        fromDate: _effectiveFromDate,
        toDate: _effectiveToDate,
        status: _selectedStatus,
        doctorId: _selectedDoctorId,
        clinicId: _selectedClinicId,
      );
      if (!mounted) return;

      if (res['success'] != true || res['bytes'] == null) {
        setState(() {
          _errorMessage = (res['message'] ?? 'Download failed. Please try again.').toString();
        });
        return;
      }

      final rawBytes = res['bytes'];
      final bytes = rawBytes is Uint8List
          ? rawBytes
          : (rawBytes is List<int> ? Uint8List.fromList(rawBytes) : Uint8List(0));
      if (bytes.isEmpty) {
        setState(() => _errorMessage = 'Export file returned empty bytes.');
        return;
      }

      final fileName = (res['fileName'] ?? 'gs_health_$_selectedCategory.$format').toString();
      final mimeType = (res['mimeType'] ?? 'application/octet-stream').toString();
      final recordCount = (res['recordCount'] as num?)?.toInt() ?? _matchingRecords;

      final saved = widget.onSaveFileOverride != null
          ? await widget.onSaveFileOverride!(bytes: bytes, fileName: fileName, mimeType: mimeType)
          : await RecordFileHelper.downloadRecordFile(bytes: bytes, fileName: fileName, mimeType: mimeType);

      if (!mounted) return;
      if (saved) {
        setState(() {
          _successMessage = 'Downloaded "$fileName" ($recordCount exported records).';
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('Exported $recordCount records to $fileName'),
            backgroundColor: const Color(0xFF059669),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        setState(() {
          _errorMessage = 'Export generated ($recordCount records), but your device could not save "$fileName".';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingFormat = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCat = _categories.firstWhere(
      (c) => c.key == _selectedCategory,
      orElse: () => _categories.first,
    );

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeaderCard(),
          const SizedBox(height: 16),

          // 1. Category Selector
          _sectionCard(
            title: '1. Select Data Category',
            subtitle: 'Choose which GS Health dataset to export. Sensitive credentials and tokens are never included.',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _categories.map((cat) {
                final selected = cat.key == _selectedCategory;
                return ChoiceChip(
                  key: Key('admin_export_cat_${cat.key}'),
                  avatar: Icon(
                    cat.icon,
                    size: 16,
                    color: selected ? Colors.white : AppTheme.gsNavy,
                  ),
                  label: Text(
                    cat.label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : AppTheme.gsNavy,
                    ),
                  ),
                  selected: selected,
                  selectedColor: AppTheme.gsNavy,
                  backgroundColor: const Color(0xFFF1F5F9),
                  onSelected: _downloadingFormat != null
                      ? null
                      : (_) {
                          setState(() {
                            _selectedCategory = cat.key;
                            _selectedStatus = 'All';
                            _statusFieldGen++;
                            _successMessage = null;
                          });
                          _loadPreview();
                        },
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),

          // 2. Filters Card
          _sectionCard(
            title: '2. Export Filters',
            subtitle: 'Filter by date range, status, doctor, or clinic — or keep "All Available Dates" enabled to export everything.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile.adaptive(
                  key: const Key('admin_export_all_dates_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Download All Available Dates',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                  ),
                  subtitle: const Text(
                    'Turn off to filter records by a specific From Date and To Date range.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                  ),
                  value: _allDates,
                  activeTrackColor: AppTheme.gsNavy,
                  onChanged: _downloadingFormat != null
                      ? null
                      : (val) {
                          setState(() => _allDates = val);
                          _loadPreview();
                        },
                ),
                if (!_allDates) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('admin_export_from_date_btn'),
                        onPressed: () => _pickDate(isFrom: true),
                        icon: const Icon(Icons.date_range_rounded, size: 16),
                        label: Text(
                          _fromDate != null ? 'From: ${_formatYmd(_fromDate!)}' : 'Select From Date',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const Key('admin_export_to_date_btn'),
                        onPressed: () => _pickDate(isFrom: false),
                        icon: const Icon(Icons.event_rounded, size: 16),
                        label: Text(
                          _toDate != null ? 'To: ${_formatYmd(_toDate!)}' : 'Select To Date',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 200,
                      child: KeyedSubtree(
                        key: ValueKey('status_wrap_${_selectedCategory}_$_statusFieldGen'),
                        child: DropdownButtonFormField<String>(
                          key: const Key('admin_export_status_dropdown'),
                          initialValue: _statusOptionsForCategory(_selectedCategory).contains(_selectedStatus)
                              ? _selectedStatus
                              : 'All',
                          isExpanded: true,
                          isDense: true,
                          decoration: InputDecoration(
                            labelText: 'Status',
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          items: _statusOptionsForCategory(_selectedCategory)
                              .map((s) => DropdownMenuItem(value: s, child: Text(s, overflow: TextOverflow.ellipsis)))
                              .toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() => _selectedStatus = val);
                            _loadPreview();
                          },
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        key: const Key('admin_export_doctor_dropdown'),
                        initialValue: _selectedDoctorId,
                        isExpanded: true,
                        isDense: true,
                        decoration: InputDecoration(
                          labelText: 'Doctor',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        items: [
                          const DropdownMenuItem(value: 'All', child: Text('All Doctors')),
                          ..._doctorOptions.map(
                            (d) => DropdownMenuItem(
                              value: d['id'],
                              child: Text(d['name'] ?? d['id']!, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() => _selectedDoctorId = val);
                          _loadPreview();
                        },
                      ),
                    ),
                    SizedBox(
                      width: 230,
                      child: DropdownButtonFormField<String>(
                        key: const Key('admin_export_clinic_dropdown'),
                        initialValue: _selectedClinicId,
                        isExpanded: true,
                        isDense: true,
                        decoration: InputDecoration(
                          labelText: 'Clinic',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        items: [
                          const DropdownMenuItem(value: 'All', child: Text('All Clinics')),
                          ..._clinicOptions.map(
                            (c) => DropdownMenuItem(
                              value: c['id'],
                              child: Text(c['name'] ?? c['id']!, overflow: TextOverflow.ellipsis),
                            ),
                          ),
                        ],
                        onChanged: (val) {
                          if (val == null) return;
                          setState(() => _selectedClinicId = val);
                          _loadPreview();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      key: const Key('admin_export_reset_btn'),
                      onPressed: _downloadingFormat != null ? null : _resetFilters,
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('Reset Filters'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _isLoadingPreview ? null : _loadPreview,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Refresh Count'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. Preview Summary & Download Format Buttons
          _sectionCard(
            title: '3. Export Summary & Download Format',
            subtitle: _categoryDescription.isNotEmpty
                ? _categoryDescription
                : 'Select your preferred format to download matching records.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final infoRow = Row(
                        children: [
                          Icon(activeCat.icon, color: AppTheme.gsNavy, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  activeCat.label,
                                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  _allDates
                                      ? 'Date Range: All Available Dates'
                                      : 'Date Range: ${_effectiveFromDate ?? 'Start'} to ${_effectiveToDate ?? 'Present'}',
                                  style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                      final badge = _isLoadingPreview
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2))
                          : Container(
                              key: const Key('admin_export_record_count_badge'),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: AppTheme.gsNavy,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                '$_matchingRecords matching records',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                            );
                      if (constraints.maxWidth < 420) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            infoRow,
                            const SizedBox(height: 10),
                            badge,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: infoRow),
                          const SizedBox(width: 12),
                          badge,
                        ],
                      );
                    },
                  ),
                ),
                if (_columnLabels.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Included Columns: ${_columnLabels.join(' • ')}',
                    style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                  ),
                ],
                const SizedBox(height: 14),

                if (_errorMessage != null)
                  _statusAlert(_errorMessage!, isError: true),
                if (_successMessage != null)
                  _statusAlert(_successMessage!, isError: false),

                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _formatButton(
                      key: const Key('admin_export_download_xlsx_btn'),
                      format: 'xlsx',
                      label: 'Download Excel (.xlsx)',
                      sublabel: 'Styled workbook + summary sheet',
                      icon: Icons.table_chart_rounded,
                      color: const Color(0xFF047857),
                    ),
                    _formatButton(
                      key: const Key('admin_export_download_csv_btn'),
                      format: 'csv',
                      label: 'Download CSV (.csv)',
                      sublabel: 'UTF-8 spreadsheet compatible',
                      icon: Icons.description_outlined,
                      color: AppTheme.gsNavy,
                    ),
                    _formatButton(
                      key: const Key('admin_export_download_pdf_btn'),
                      format: 'pdf',
                      label: 'Download PDF (.pdf)',
                      sublabel: 'Landscape summary report',
                      icon: Icons.picture_as_pdf_rounded,
                      color: AppTheme.gsRed,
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
                child: const Icon(Icons.download_for_offline_rounded, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Data Export — Download Reports',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Export filtered GS Health datasets in Excel (.xlsx), CSV (.csv), or PDF (.pdf)',
                      style: TextStyle(fontSize: 12, color: Color(0xFFCBD5E1)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          );
          final shield = Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.shield_outlined, size: 14, color: Colors.white),
                SizedBox(width: 5),
                Text(
                  'Main Admin Protected',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ],
            ),
          );
          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleRow,
                const SizedBox(height: 10),
                shield,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleRow),
              const SizedBox(width: 12),
              shield,
            ],
          );
        },
      ),
    );
  }

  Widget _sectionCard({
    required String title,
    required String subtitle,
    required Widget child,
  }) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: AppTheme.gsNavy)),
              const SizedBox(height: 2),
              Text(subtitle, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              const SizedBox(height: 12),
              child,
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusAlert(String text, {required bool isError}) {
    return Container(
      key: Key(isError ? 'admin_export_error_alert' : 'admin_export_success_alert'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isError ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isError ? const Color(0xFFFECACA) : const Color(0xFFA7F3D0)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            size: 18,
            color: isError ? AppTheme.gsRed : const Color(0xFF059669),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: isError ? const Color(0xFF991B1B) : const Color(0xFF065F46),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _formatButton({
    required Key key,
    required String format,
    required String label,
    required String sublabel,
    required IconData icon,
    required Color color,
  }) {
    final isThisLoading = _downloadingFormat == format;
    final isBusy = _downloadingFormat != null;

    return SizedBox(
      width: 228,
      child: ElevatedButton(
        key: key,
        onPressed: isBusy ? null : () => _triggerDownload(format),
        style: ElevatedButton.styleFrom(
          backgroundColor: color,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          elevation: 0,
        ),
        child: Row(
          children: [
            if (isThisLoading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
              )
            else
              Icon(icon, size: 20, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isThisLoading ? 'Preparing...' : label,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    sublabel,
                    style: TextStyle(fontSize: 10.5, color: Colors.white.withValues(alpha: 0.85)),
                    maxLines: 1,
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
}
