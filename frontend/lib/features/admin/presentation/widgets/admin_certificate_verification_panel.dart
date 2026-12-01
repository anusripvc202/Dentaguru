import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/record_file_helper.dart';

/// Dedicated Admin Dashboard panel for:
/// 1. Doctor Certificate Verification (Medical / Dental Council Registration Certificate)
/// 2. Clinic Certificate Verification (DM&HO Registration Certificate)
/// Supports View Certificate (secure Admin-only preview), Download Certificate,
/// Approve, Reject (with mandatory reason), status filters, existing unverified
/// account review, and Audit History.
class AdminCertificateVerificationPanel extends StatefulWidget {
  final VoidCallback? onVerificationChanged;

  const AdminCertificateVerificationPanel({
    super.key,
    this.onVerificationChanged,
  });

  @override
  State<AdminCertificateVerificationPanel> createState() =>
      _AdminCertificateVerificationPanelState();
}

class _AdminCertificateVerificationPanelState
    extends State<AdminCertificateVerificationPanel> {
  int _activeSection = 0; // 0 = Doctor Certificate Verification, 1 = Clinic Certificate Verification
  String _statusFilter = 'ALL';
  final TextEditingController _searchCtrl = TextEditingController();

  bool _isLoadingDoctors = false;
  bool _isLoadingClinics = false;
  List<Map<String, dynamic>> _doctors = [];
  List<Map<String, dynamic>> _clinics = [];
  Map<String, dynamic> _doctorSummary = {};
  Map<String, dynamic> _clinicSummary = {};
  String? _errorMessage;
  String? _busyItemId;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadDoctors(),
      _loadClinics(),
    ]);
  }

  Future<void> _loadDoctors() async {
    setState(() {
      _isLoadingDoctors = true;
      _errorMessage = null;
    });
    final res = await ApiService().fetchAdminDoctorsForVerification();
    if (!mounted) return;
    setState(() {
      _isLoadingDoctors = false;
      if (res['success'] == true) {
        final raw = (res['doctors'] ?? res['dentists'] ?? const []) as List;
        _doctors = raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
        _doctorSummary = res['summary'] is Map
            ? Map<String, dynamic>.from(res['summary'] as Map)
            : <String, dynamic>{};
      } else {
        _errorMessage = (res['message'] ?? 'Failed to load doctor certificates.').toString();
      }
    });
  }

  Future<void> _loadClinics() async {
    setState(() {
      _isLoadingClinics = true;
      _errorMessage = null;
    });
    final res = await ApiService().fetchAdminClinicsForVerification();
    if (!mounted) return;
    setState(() {
      _isLoadingClinics = false;
      if (res['success'] == true) {
        final raw = (res['clinics'] ?? const []) as List;
        _clinics = raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
        _clinicSummary = res['summary'] is Map
            ? Map<String, dynamic>.from(res['summary'] as Map)
            : <String, dynamic>{};
      } else {
        _errorMessage = (res['message'] ?? 'Failed to load clinic certificates.').toString();
      }
    });
  }

  List<Map<String, dynamic>> get _filteredItems {
    final source = _activeSection == 0 ? _doctors : _clinics;
    final query = _searchCtrl.text.trim().toLowerCase();
    return source.where((item) {
      final status = (item['verificationStatus'] ?? 'PENDING_VERIFICATION').toString().toUpperCase();
      final hasCert = item['hasCertificate'] == true;
      if (_statusFilter == 'MISSING_CERTIFICATE') {
        if (hasCert) return false;
      } else if (_statusFilter != 'ALL' && status != _statusFilter) {
        return false;
      }
      if (query.isNotEmpty) {
        final hay = [
          item['name'],
          item['clinicName'],
          item['specialty'],
          item['qualification'],
          item['licenseNumber'],
          item['phone'],
          item['clinicAddress'],
          item['location'],
        ].map((v) => (v ?? '').toString().toLowerCase()).join(' ');
        if (!hay.contains(query)) return false;
      }
      return true;
    }).toList();
  }

  Future<void> _handleViewCertificate(String entityType, Map<String, dynamic> item) async {
    final entityId = (item['id'] ?? '').toString();
    setState(() => _busyItemId = entityId);
    final res = await ApiService().adminFetchVerificationCertificate(
      entityType: entityType,
      entityId: entityId,
    );
    if (!mounted) return;
    setState(() => _busyItemId = null);

    if (res['success'] != true || (res['base64'] ?? '').toString().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Unable to load certificate document.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      return;
    }

    final fileName = (res['fileName'] ?? item['certificateFileName'] ?? 'certificate').toString();
    final mimeType = (res['mimeType'] ?? item['certificateMimeType'] ?? 'application/pdf').toString().toLowerCase();
    final bytes = base64Decode(res['base64'].toString());
    final isImage = mimeType.startsWith('image/');

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(
                isImage ? Icons.image_outlined : Icons.picture_as_pdf_rounded,
                color: isImage ? AppTheme.gsNavy : AppTheme.gsRed,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  fileName,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 480),
            child: SingleChildScrollView(
              child: isImage
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Unable to render image preview. Use Download Certificate to open.'),
                        ),
                      ),
                    )
                  : Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.picture_as_pdf_rounded, size: 52, color: AppTheme.gsRed),
                          const SizedBox(height: 10),
                          Text(
                            fileName,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Private PDF Document · ${RecordFileHelper.formatFileSize(bytes.length)}',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                          ),
                          const SizedBox(height: 12),
                          const Text(
                            'Secured via Admin-only authenticated stream. Click Download Certificate to open locally.',
                            style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('Close'),
            ),
            ElevatedButton.icon(
              key: const Key('admin_cert_preview_download_btn'),
              onPressed: () async {
                await RecordFileHelper.downloadOrOpenFile(
                  bytes: bytes,
                  fileName: fileName,
                  mimeType: mimeType,
                );
              },
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Download Certificate'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleDownloadCertificate(String entityType, Map<String, dynamic> item) async {
    final entityId = (item['id'] ?? '').toString();
    setState(() => _busyItemId = entityId);
    final res = await ApiService().adminFetchVerificationCertificate(
      entityType: entityType,
      entityId: entityId,
    );
    if (!mounted) return;
    setState(() => _busyItemId = null);

    if (res['success'] != true || (res['base64'] ?? '').toString().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Unable to download certificate.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      return;
    }

    final fileName = (res['fileName'] ?? item['certificateFileName'] ?? 'certificate.pdf').toString();
    final mimeType = (res['mimeType'] ?? item['certificateMimeType'] ?? 'application/pdf').toString();
    final bytes = base64Decode(res['base64'].toString());
    await RecordFileHelper.downloadOrOpenFile(
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Downloaded $fileName securely.'),
        backgroundColor: AppTheme.gsNavy,
      ),
    );
  }

  Future<void> _handleApprove(String entityType, Map<String, dynamic> item) async {
    final entityId = (item['id'] ?? '').toString();
    setState(() => _busyItemId = entityId);
    final res = await ApiService().adminReviewVerification(
      entityType: entityType,
      entityId: entityId,
      status: 'APPROVED',
    );
    if (!mounted) return;
    setState(() => _busyItemId = null);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Verification approved successfully.').toString()),
          backgroundColor: const Color(0xFF047857),
        ),
      );
      widget.onVerificationChanged?.call();
      await _loadAll();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Failed to approve certificate.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
  }

  Future<void> _handleReject(String entityType, Map<String, dynamic> item) async {
    final entityId = (item['id'] ?? '').toString();
    final reasonCtrl = TextEditingController();
    String? validationErr;

    final String? confirmedReason = await showDialog<String>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Text(
                'Reject ${entityType == "clinic" ? "Clinic DM&HO" : "Doctor"} Certificate',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Enter a clear rejection reason. This reason will be shown to the applicant so they can upload a corrected certificate.',
                    style: TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('admin_reject_reason_field'),
                    controller: reasonCtrl,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: 'Rejection Reason *',
                      hintText: 'e.g. Council registration number is blurred or expired',
                      errorText: validationErr,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  key: const Key('admin_confirm_reject_btn'),
                  onPressed: () {
                    final r = reasonCtrl.text.trim();
                    if (r.isEmpty) {
                      setDialogState(() {
                        validationErr = 'Rejection reason is required.';
                      });
                      return;
                    }
                    Navigator.of(dialogCtx).pop(r);
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsRed,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('Reject Certificate'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmedReason == null || confirmedReason.isEmpty || !mounted) return;

    setState(() => _busyItemId = entityId);
    final res = await ApiService().adminReviewVerification(
      entityType: entityType,
      entityId: entityId,
      status: 'REJECTED',
      rejectionReason: confirmedReason,
    );
    if (!mounted) return;
    setState(() => _busyItemId = null);

    if (res['success'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Certificate rejected and applicant notified.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      widget.onVerificationChanged?.call();
      await _loadAll();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text((res['message'] ?? 'Failed to reject certificate.').toString()),
          backgroundColor: AppTheme.gsRed,
        ),
      );
    }
  }

  void _showAuditHistoryDialog(Map<String, dynamic> item) {
    final history = (item['auditHistory'] is List)
        ? (item['auditHistory'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Verification Audit History', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        content: SizedBox(
          width: 440,
          child: history.isEmpty
              ? const Text('No verification audit entries recorded yet.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: history.length,
                  separatorBuilder: (_, __) => const Divider(height: 16),
                  itemBuilder: (_, idx) {
                    final entry = history[idx];
                    final action = (entry['action'] ?? entry['newStatus'] ?? '').toString();
                    final reviewer = (entry['reviewerName'] ?? entry['reviewer_name'] ?? 'Admin').toString();
                    final reason = (entry['rejectionReason'] ?? entry['rejection_reason'] ?? '').toString();
                    final ts = (entry['createdAt'] ?? entry['created_at'] ?? '').toString();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Flexible(
                              child: Text(
                                action,
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: AppTheme.gsNavy),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              ts.length >= 10 ? ts.substring(0, 10) : ts,
                              style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text('By: $reviewer', style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
                        if (reason.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              'Reason: $reason',
                              style: const TextStyle(fontSize: 12, color: AppTheme.gsRed, fontWeight: FontWeight.w600),
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogCtx).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = _activeSection == 0 ? _isLoadingDoctors : _isLoadingClinics;
    final items = _filteredItems;
    final summary = _activeSection == 0 ? _doctorSummary : _clinicSummary;

    return RefreshIndicator(
      onRefresh: _loadAll,
      child: ListView(
        key: const Key('admin_certificate_verification_panel'),
        padding: const EdgeInsets.all(16),
        children: [
          // Header
          Row(
            children: [
              const Icon(Icons.verified_user_rounded, color: AppTheme.gsNavy, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Document & Certificate Verification',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    Text(
                      'Review Doctor Council & Clinic DM&HO certificates before approving public visibility.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh',
                onPressed: _loadAll,
                icon: const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Two Separate Verification Sections
          Row(
            children: [
              Expanded(
                child: _buildSectionTab(
                  key: const Key('admin_verify_doctors_tab'),
                  title: 'Doctor Certificate Verification',
                  count: _doctors.length,
                  selected: _activeSection == 0,
                  icon: Icons.medical_services_outlined,
                  onTap: () => setState(() => _activeSection = 0),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildSectionTab(
                  key: const Key('admin_verify_clinics_tab'),
                  title: 'Clinic Certificate Verification',
                  count: _clinics.length,
                  selected: _activeSection == 1,
                  icon: Icons.local_hospital_outlined,
                  onTap: () => setState(() => _activeSection = 1),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Search + Status Filters
          TextField(
            key: const Key('admin_verify_search_field'),
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: _activeSection == 0
                  ? 'Search doctor by name, speciality, council reg no., phone...'
                  : 'Search clinic by name, address, phone...',
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildFilterChip('ALL', 'All (${summary['total'] ?? (_activeSection == 0 ? _doctors.length : _clinics.length)})'),
              _buildFilterChip('PENDING_VERIFICATION', 'Pending (${summary['pending'] ?? 0})'),
              _buildFilterChip('RESUBMITTED', 'Resubmitted (${summary['resubmitted'] ?? 0})'),
              _buildFilterChip('APPROVED', 'Approved (${summary['approved'] ?? 0})'),
              _buildFilterChip('REJECTED', 'Rejected (${summary['rejected'] ?? 0})'),
              _buildFilterChip('MISSING_CERTIFICATE', 'No Certificate (${summary['missingCertificate'] ?? 0})'),
            ],
          ),
          const SizedBox(height: 16),

          if (_errorMessage != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Text(_errorMessage!, style: const TextStyle(color: AppTheme.gsRed, fontSize: 12.5)),
            ),

          if (isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator(color: AppTheme.gsNavy)),
            )
          else if (items.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  Icon(Icons.fact_check_outlined, size: 40, color: Colors.grey.shade400),
                  const SizedBox(height: 10),
                  Text(
                    'No ${_activeSection == 0 ? "doctor" : "clinic"} verification records match this filter.',
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 13.5),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          else
            ...items.map((item) => _activeSection == 0
                ? _buildDoctorVerificationCard(item)
                : _buildClinicVerificationCard(item)),
        ],
      ),
    );
  }

  Widget _buildSectionTab({
    required Key key,
    required String title,
    required int count,
    required bool selected,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? AppTheme.gsNavy : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : AppTheme.gsNavy),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$title ($count)',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : AppTheme.gsNavy,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(String code, String label) {
    final selected = _statusFilter == code;
    return ChoiceChip(
      key: Key('admin_verify_filter_$code'),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: selected ? Colors.white : AppTheme.gsNavy,
        ),
      ),
      selected: selected,
      selectedColor: AppTheme.gsNavy,
      backgroundColor: Colors.white,
      onSelected: (_) => setState(() => _statusFilter = code),
    );
  }

  Widget _buildStatusPill(String status, String label) {
    Color bg;
    Color fg;
    switch (status.toUpperCase()) {
      case 'APPROVED':
        bg = const Color(0xFFECFDF5);
        fg = const Color(0xFF047857);
        break;
      case 'REJECTED':
        bg = const Color(0xFFFEF2F2);
        fg = AppTheme.gsRed;
        break;
      case 'RESUBMITTED':
        bg = const Color(0xFFEFF6FF);
        fg = AppTheme.gsNavy;
        break;
      default:
        bg = const Color(0xFFFFFBEB);
        fg = const Color(0xFFB45309);
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }

  Widget _buildDoctorVerificationCard(Map<String, dynamic> doc) {
    final id = (doc['id'] ?? '').toString();
    final name = (doc['name'] ?? 'Doctor').toString();
    final specialty = (doc['specialty'] ?? '').toString();
    final qualification = (doc['qualification'] ?? '').toString();
    final license = (doc['licenseNumber'] ?? '').toString();
    final phone = (doc['phone'] ?? '').toString();
    final status = (doc['verificationStatus'] ?? 'PENDING_VERIFICATION').toString();
    final statusLabel = (doc['statusLabel'] ?? 'Pending Verification').toString();
    final hasCert = doc['hasCertificate'] == true;
    final certName = (doc['certificateFileName'] ?? '').toString();
    final submittedAt = (doc['submittedAt'] ?? '').toString();
    final rejectionReason = (doc['rejectionReason'] ?? '').toString();
    final isBusy = _busyItemId == id;

    return Container(
      key: Key('admin_doctor_verify_card_$id'),
      margin: const EdgeInsets.only(bottom: 12),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [specialty, qualification].where((s) => s.trim().isNotEmpty).join(' · '),
                      style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildStatusPill(status, statusLabel),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              if (license.isNotEmpty) _infoTag(Icons.badge_outlined, 'Council Reg: $license'),
              if (phone.isNotEmpty) _infoTag(Icons.phone_outlined, phone),
              if (submittedAt.isNotEmpty)
                _infoTag(Icons.calendar_today_outlined, 'Submitted: ${submittedAt.length >= 10 ? submittedAt.substring(0, 10) : submittedAt}'),
            ],
          ),
          const SizedBox(height: 8),
          _buildCertificateRow(
            hasCert: hasCert,
            fileName: certName,
            fallbackLabel: 'Medical / Dental Council Certificate',
            isLegacy: doc['isLegacyUnverified'] == true,
          ),
          if (rejectionReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Rejection Reason: $rejectionReason',
              style: const TextStyle(fontSize: 12, color: AppTheme.gsRed, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 12),
          _buildAdminActionButtons(
            entityType: 'doctor',
            item: doc,
            hasCert: hasCert,
            isBusy: isBusy,
          ),
        ],
      ),
    );
  }

  Widget _buildClinicVerificationCard(Map<String, dynamic> clinic) {
    final id = (clinic['id'] ?? '').toString();
    final clinicName = (clinic['clinicName'] ?? 'Clinic').toString();
    final address = (clinic['clinicAddress'] ?? clinic['location'] ?? '').toString();
    final phone = (clinic['phone'] ?? '').toString();
    final status = (clinic['verificationStatus'] ?? 'PENDING_VERIFICATION').toString();
    final statusLabel = (clinic['statusLabel'] ?? 'Pending Verification').toString();
    final hasCert = clinic['hasCertificate'] == true;
    final certName = (clinic['certificateFileName'] ?? '').toString();
    final submittedAt = (clinic['submittedAt'] ?? '').toString();
    final rejectionReason = (clinic['rejectionReason'] ?? '').toString();
    final isBusy = _busyItemId == id;

    return Container(
      key: Key('admin_clinic_verify_card_$id'),
      margin: const EdgeInsets.only(bottom: 12),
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      clinicName,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    if (address.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        address,
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _buildStatusPill(status, statusLabel),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              if (phone.isNotEmpty) _infoTag(Icons.phone_outlined, phone),
              if (submittedAt.isNotEmpty)
                _infoTag(Icons.calendar_today_outlined, 'Submitted: ${submittedAt.length >= 10 ? submittedAt.substring(0, 10) : submittedAt}'),
            ],
          ),
          const SizedBox(height: 8),
          _buildCertificateRow(
            hasCert: hasCert,
            fileName: certName,
            fallbackLabel: 'DM&HO Registration Certificate',
            isLegacy: clinic['isLegacyUnverified'] == true,
          ),
          if (rejectionReason.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Rejection Reason: $rejectionReason',
              style: const TextStyle(fontSize: 12, color: AppTheme.gsRed, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 12),
          _buildAdminActionButtons(
            entityType: 'clinic',
            item: clinic,
            hasCert: hasCert,
            isBusy: isBusy,
          ),
        ],
      ),
    );
  }

  Widget _infoTag(IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: AppTheme.textMuted),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildCertificateRow({
    required bool hasCert,
    required String fileName,
    required String fallbackLabel,
    required bool isLegacy,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: hasCert ? const Color(0xFFF8FAFC) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasCert ? const Color(0xFFE2E8F0) : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasCert ? Icons.description_outlined : Icons.warning_amber_rounded,
            size: 16,
            color: hasCert ? AppTheme.gsNavy : const Color(0xFFB45309),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hasCert
                  ? '$fallbackLabel: ${fileName.isNotEmpty ? fileName : "Uploaded"}'
                  : (isLegacy
                      ? 'Existing account without uploaded $fallbackLabel (Requires Admin Review)'
                      : 'No $fallbackLabel uploaded yet'),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: hasCert ? AppTheme.gsNavy : const Color(0xFF92400E),
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdminActionButtons({
    required String entityType,
    required Map<String, dynamic> item,
    required bool hasCert,
    required bool isBusy,
  }) {
    final id = (item['id'] ?? '').toString();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (hasCert)
          OutlinedButton.icon(
            key: Key('admin_view_cert_${entityType}_$id'),
            onPressed: isBusy ? null : () => _handleViewCertificate(entityType, item),
            icon: const Icon(Icons.visibility_outlined, size: 15),
            label: const Text('View Certificate', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.gsNavy,
              side: const BorderSide(color: AppTheme.gsNavy),
            ),
          ),
        if (hasCert)
          OutlinedButton.icon(
            key: Key('admin_download_cert_${entityType}_$id'),
            onPressed: isBusy ? null : () => _handleDownloadCertificate(entityType, item),
            icon: const Icon(Icons.download_rounded, size: 15),
            label: const Text('Download Certificate', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.gsNavy,
              side: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
          ),
        ElevatedButton.icon(
          key: Key('admin_approve_${entityType}_$id'),
          onPressed: isBusy ? null : () => _handleApprove(entityType, item),
          icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
          label: const Text('Approve', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF047857),
            foregroundColor: Colors.white,
            elevation: 0,
          ),
        ),
        ElevatedButton.icon(
          key: Key('admin_reject_${entityType}_$id'),
          onPressed: isBusy ? null : () => _handleReject(entityType, item),
          icon: const Icon(Icons.cancel_outlined, size: 15),
          label: const Text('Reject', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.gsRed,
            foregroundColor: Colors.white,
            elevation: 0,
          ),
        ),
        TextButton.icon(
          key: Key('admin_audit_${entityType}_$id'),
          onPressed: () => _showAuditHistoryDialog(item),
          icon: const Icon(Icons.history_rounded, size: 15),
          label: const Text('Audit Log', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
