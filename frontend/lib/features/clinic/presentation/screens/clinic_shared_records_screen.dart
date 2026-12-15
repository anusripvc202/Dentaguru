import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Clinic Dashboard — Authorized Shared Health Records Screen.
///
/// Displays ONLY health records explicitly shared by patients with this clinic,
/// preserving patient identity, sharing date, and record details.
/// File viewing & downloading strictly uses authenticated private signed URLs
/// via `GET /api/v1/records/:id/access` (never public storage URLs).
class ClinicSharedRecordsScreen extends StatefulWidget {
  final String clinicName;
  final String clinicId;

  const ClinicSharedRecordsScreen({
    super.key,
    required this.clinicName,
    this.clinicId = '',
  });

  @override
  State<ClinicSharedRecordsScreen> createState() => _ClinicSharedRecordsScreenState();
}

class _ClinicSharedRecordsScreenState extends State<ClinicSharedRecordsScreen> {
  final PatientProblemService _service = PatientProblemService();
  bool _isLoading = true;
  String _searchQuery = '';
  String? _openingRecordId;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChanged);
    _loadSharedRecords();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadSharedRecords() async {
    setState(() => _isLoading = true);
    await _service.syncClinicSharedRecordsFromApi(
      clinicId: widget.clinicId.trim().isNotEmpty ? widget.clinicId.trim() : null,
    );
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  String _formatDateLabel(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final parsed = DateTime.tryParse(clean);
    if (parsed == null) return clean.contains('T') ? clean.split('T').first : clean;
    final local = parsed.toLocal();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year}, $hh:$mm';
  }

  Future<void> _openAuthenticatedRecord(Map<String, dynamic> record) async {
    final recId = (record['id'] ?? '').toString().trim();
    if (recId.isEmpty) return;

    setState(() => _openingRecordId = recId);
    final accessRes = await ApiService().fetchRecordFileAccess(recId);
    if (!mounted) return;
    setState(() => _openingRecordId = null);

    if (accessRes['success'] != true || accessRes['authorized'] != true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (accessRes['message'] ?? 'Access denied or sharing permission was revoked.').toString(),
          ),
          backgroundColor: AppTheme.gsRed,
        ),
      );
      await _loadSharedRecords();
      return;
    }

    final signedUrl = (accessRes['signedUrl'] ?? '').toString().trim();
    final freshRecord = accessRes['record'] is Map
        ? Map<String, dynamic>.from(accessRes['record'] as Map)
        : record;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _buildRecordDetailSheet(ctx, freshRecord, signedUrl),
    );
  }

  Widget _buildRecordDetailSheet(
    BuildContext ctx,
    Map<String, dynamic> rec,
    String signedUrl,
  ) {
    final title = (rec['title'] ?? 'Health Record').toString();
    final category = (rec['category'] ?? 'Medical Report').toString();
    final patientName = (rec['patientName'] ?? rec['sharedByPatientName'] ?? 'Patient').toString();
    final sharedAt = _formatDateLabel((rec['sharedAt'] ?? rec['updatedAt'] ?? '').toString());
    final recordDate = _formatDateLabel((rec['recordDate'] ?? rec['date'] ?? '').toString());
    final description = (rec['description'] ?? rec['diagnosis'] ?? '').toString().trim();
    final doctorName = (rec['doctorName'] ?? '').toString().trim();
    final fileName = (rec['fileName'] ?? '').toString().trim();
    final items = rec['items'] is List ? (rec['items'] as List) : const [];

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppTheme.gsNavy.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(Icons.description_rounded, color: AppTheme.gsNavy, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        category,
                        style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const Divider(height: 24, color: Color(0xFFE2E8F0)),
            _detailRow(Icons.person_rounded, 'Patient', patientName),
            if (sharedAt.isNotEmpty) _detailRow(Icons.schedule_rounded, 'Shared On', sharedAt),
            if (recordDate.isNotEmpty) _detailRow(Icons.event_note_rounded, 'Record Date', recordDate),
            if (doctorName.isNotEmpty) _detailRow(Icons.medical_services_rounded, 'Doctor', doctorName),
            if (fileName.isNotEmpty) _detailRow(Icons.attach_file_rounded, 'File', fileName),
            if (description.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'Clinical Details / Notes',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Text(
                  description,
                  style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark, height: 1.4),
                ),
              ),
            ],
            if (items.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text(
                'Prescription Items',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
              ),
              const SizedBox(height: 6),
              ...items.map((item) {
                final label = item is Map
                    ? '${item['medicine'] ?? item['name'] ?? 'Medication'} ${item['dosage'] ?? ''}'.trim()
                    : item.toString();
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.medication_rounded, size: 14, color: AppTheme.gsNavy),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          label,
                          style: const TextStyle(fontSize: 12, color: AppTheme.textDark),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (signedUrl.isNotEmpty) ...[
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final uri = Uri.tryParse(signedUrl);
                    if (uri != null) {
                      await launchUrl(uri, mode: LaunchMode.externalApplication);
                    }
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text(
                    'Open / Download Authenticated Document',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _detailRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppTheme.gsNavy),
          const SizedBox(width: 8),
          Text(
            '$label: ',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textDark),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allShared = _service.clinicSharedRecords;
    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? allShared
        : allShared.where((r) {
            final title = (r['title'] ?? '').toString().toLowerCase();
            final patient = (r['patientName'] ?? r['sharedByPatientName'] ?? '').toString().toLowerCase();
            final category = (r['category'] ?? '').toString().toLowerCase();
            return title.contains(q) || patient.contains(q) || category.contains(q);
          }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppTheme.textDark,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Shared Patient Records',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textDark),
            ),
            Text(
              widget.clinicName,
              style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadSharedRecords,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppTheme.gsNavy,
        onRefresh: _loadSharedRecords,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            TextField(
              key: const Key('clinic_shared_records_search'),
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Search by patient name, record title, or category...',
                prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.textMuted),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_isLoading && allShared.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator(color: AppTheme.gsNavy)),
              )
            else if (filtered.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    Icon(Icons.folder_shared_outlined, size: 40, color: AppTheme.gsNavy.withValues(alpha: 0.45)),
                    const SizedBox(height: 10),
                    Text(
                      allShared.isEmpty ? 'No Shared Patient Records Yet' : 'No Matching Records Found',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textDark),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      allShared.isEmpty
                          ? 'Health records shared by patients with ${widget.clinicName} will appear here.'
                          : 'Try searching with another patient name or record category.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                    ),
                  ],
                ),
              )
            else
              ...filtered.map((rec) {
                final recId = (rec['id'] ?? '').toString();
                final title = (rec['title'] ?? 'Health Record').toString();
                final category = (rec['category'] ?? 'Medical Report').toString();
                final patientName = (rec['patientName'] ?? rec['sharedByPatientName'] ?? 'Patient').toString();
                final sharedAt = _formatDateLabel((rec['sharedAt'] ?? rec['updatedAt'] ?? rec['date'] ?? '').toString());
                final isOpening = _openingRecordId == recId;

                return Container(
                  key: Key('clinic_shared_record_card_$recId'),
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.gsNavy.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.description_rounded, color: AppTheme.gsNavy, size: 20),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.textDark,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$category • Patient: $patientName',
                                  style: const TextStyle(fontSize: 12, color: AppTheme.textMedium),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (sharedAt.isNotEmpty)
                                  Text(
                                    'Shared on $sharedAt',
                                    style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            key: Key('clinic_view_shared_record_$recId'),
                            onPressed: isOpening ? null : () => _openAuthenticatedRecord(rec),
                            icon: isOpening
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                                  )
                                : const Icon(Icons.visibility_rounded, size: 15),
                            label: Text(isOpening ? 'Verifying...' : 'View Record'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: AppTheme.gsNavy),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
