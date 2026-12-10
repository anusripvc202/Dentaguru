import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Modular tab views for Admin Patient Tracking (Phase 2.2):
/// - Appointments
/// - Referrals (Sent & Received)
/// - Prescriptions & Medical Records (with authorized preview/download)
/// - Consultation History (Symptom Submissions + Completed Doctor Consultations)
/// - Assignment History (Persisted DB audit records)
/// - Patient Activity Timeline (Chronological real events + transparent unavailable info)
class AdminPatientTrackingTabs {
  static String formatDateTime(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return 'Not Recorded';
    final dt = DateTime.tryParse(s)?.toLocal();
    if (dt == null) return s;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final d = dt.day.toString().padLeft(2, '0');
    final m = months[dt.month - 1];
    final y = dt.year;
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final min = dt.minute.toString().padLeft(2, '0');
    final period = dt.hour >= 12 ? 'PM' : 'AM';
    return '$d $m $y, $h:$min $period';
  }

  static String formatDateOnly(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return 'Not Recorded';
    final dt = DateTime.tryParse(s)?.toLocal();
    if (dt == null) return s.split('T').first;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${dt.day.toString().padLeft(2, '0')} ${months[dt.month - 1]} ${dt.year}';
  }

  static ({Color bg, Color fg}) statusColors(String status) {
    final s = status.trim().toLowerCase();
    if (s.contains('completed') || s.contains('accepted') || s.contains('verified') || s.contains('resolved')) {
      return (bg: const Color(0xFFDCFCE7), fg: const Color(0xFF15803D));
    }
    if (s.contains('confirmed') || s.contains('in_progress') || s.contains('treatment')) {
      return (bg: const Color(0xFFE0F2FE), fg: const Color(0xFF0369A1));
    }
    if (s.contains('assigned') || s.contains('reassigned') || s.contains('rescheduled')) {
      return (bg: const Color(0xFFEDE9FE), fg: const Color(0xFF6D28D9));
    }
    if (s.contains('pending') || s.contains('submitted') || s.contains('delay')) {
      return (bg: const Color(0xFFFEF3C7), fg: const Color(0xFFB45309));
    }
    if (s.contains('cancel') || s.contains('reject') || s.contains('no_show') || s.contains('inactive')) {
      return (bg: const Color(0xFFFEE2E2), fg: const Color(0xFFB91C1C));
    }
    return (bg: const Color(0xFFF1F5F9), fg: const Color(0xFF334155));
  }

  static Widget statusPill(String label) {
    final c = statusColors(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: c.bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        label.replaceAll('_', ' '),
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.fg),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  static Widget emptyCard(IconData icon, String title, String subtitle) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Icon(icon, size: 38, color: AppTheme.textMuted),
          const SizedBox(height: 10),
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: AppTheme.textDark)),
          const SizedBox(height: 4),
          Text(subtitle, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB B: APPOINTMENTS
  // =========================================================================
  static Widget buildAppointmentsTab(List<dynamic> appointments) {
    if (appointments.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: emptyCard(
          Icons.calendar_today_outlined,
          'No Appointments Found',
          'This patient has no booked, rescheduled, completed, or cancelled appointments recorded yet.',
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: appointments.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final a = appointments[index] is Map ? Map<String, dynamic>.from(appointments[index]) : <String, dynamic>{};
        final status = (a['status'] ?? 'PENDING').toString().trim();
        final doctorName = (a['doctorName'] ?? 'Assigned Doctor').toString().trim();
        final specialty = (a['doctorSpecialty'] ?? '').toString().trim();
        final clinicName = (a['clinicName'] ?? '').toString().trim();
        final consultType = (a['consultationType'] ?? 'In-Person').toString().trim();
        final treatment = (a['treatment'] ?? 'Consultation').toString().trim();
        final dateStr = formatDateOnly(a['date']);
        final timeSlot = (a['timeSlot'] ?? '').toString().trim();
        final isCompleted = a['isCompleted'] == true;
        final isRescheduled = a['isRescheduled'] == true;
        final isCancelled = a['isCancelled'] == true;

        return Container(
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          treatment,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$doctorName${specialty.isNotEmpty ? " • $specialty" : ""}',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.gsNavy),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  statusPill(status),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  _infoChip(Icons.event_rounded, '$dateStr${timeSlot.isNotEmpty ? " • $timeSlot" : ""}'),
                  _infoChip(Icons.videocam_outlined, consultType),
                  if (clinicName.isNotEmpty) _infoChip(Icons.local_hospital_outlined, clinicName),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (isCompleted)
                    _flagTag('Consultation Completed${a['actualEndAt'] != null ? " (${formatDateTime(a['actualEndAt'])})" : ""}', const Color(0xFFDCFCE7), const Color(0xFF15803D)),
                  if (isRescheduled)
                    _flagTag('Rescheduled Appointment', const Color(0xFFEDE9FE), const Color(0xFF6D28D9)),
                  if (isCancelled)
                    _flagTag('Cancelled / Declined${a['cancelledAt'] != null ? " (${formatDateTime(a['cancelledAt'])})" : ""}', const Color(0xFFFEE2E2), const Color(0xFFB91C1C)),
                  if (!isCompleted && !isCancelled)
                    _flagTag('Consultation Pending Completion', const Color(0xFFF1F5F9), const Color(0xFF475569)),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // =========================================================================
  // TAB C: REFERRALS (SENT & RECEIVED)
  // =========================================================================
  static Widget buildReferralsTab({
    required List<dynamic> sent,
    required List<dynamic> received,
  }) {
    if (sent.isEmpty && received.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: emptyCard(
          Icons.share_outlined,
          'No Referrals Found',
          'This patient has neither sent nor received any referrals yet.',
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading('Sent Referrals (${sent.length})', Icons.call_made_rounded),
          const SizedBox(height: 8),
          if (sent.isEmpty)
            emptyCard(Icons.outbox_outlined, 'No Sent Referrals', 'Patient has not referred anyone yet.')
          else
            ...sent.map((r) => _buildReferralCard(r, isSent: true)),
          const SizedBox(height: 18),
          _sectionHeading('Received Referrals (${received.length})', Icons.call_received_rounded),
          const SizedBox(height: 8),
          if (received.isEmpty)
            emptyCard(Icons.move_to_inbox_outlined, 'No Received Referrals', 'No incoming referrals found for this patient.')
          else
            ...received.map((r) => _buildReferralCard(r, isSent: false)),
        ],
      ),
    );
  }

  static Widget _buildReferralCard(dynamic raw, {required bool isSent}) {
    final r = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final status = (r['status'] ?? 'PENDING').toString().trim();
    final referrerName = (r['referrerName'] ?? 'Unknown').toString().trim();
    final referredName = (r['referredPatientName'] ?? '').toString().trim();
    final destDoctor = (r['destinationDoctorName'] ?? '').toString().trim();
    final destClinic = (r['destinationClinicName'] ?? '').toString().trim();
    final destLabel = [
      if (destDoctor.isNotEmpty) destDoctor,
      if (destClinic.isNotEmpty) destClinic,
    ].join(' • ');
    final notes = (r['notes'] ?? '').toString().trim();
    final apptId = (r['appointmentId'] ?? '').toString().trim();
    final apptStatus = (r['relatedAppointmentStatus'] ?? '').toString().trim();

    return Container(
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
              Expanded(
                child: Text(
                  isSent
                      ? 'Referred: ${referredName.isNotEmpty ? referredName : "Friend / Patient"}'
                      : 'Referred by: $referrerName',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              statusPill(status),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              _infoChip(Icons.person_outline, 'Referrer: $referrerName'),
              if (destLabel.isNotEmpty) _infoChip(Icons.local_hospital_outlined, 'Destination: $destLabel'),
              _infoChip(Icons.schedule_rounded, formatDateTime(r['createdAt'])),
            ],
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(notes, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          ],
          if (apptId.isNotEmpty) ...[
            const SizedBox(height: 6),
            _flagTag(
              'Related Appointment: ${apptStatus.isNotEmpty ? apptStatus : "Linked"} (${apptId.length > 8 ? apptId.substring(0, 8) : apptId})',
              const Color(0xFFE0F2FE),
              const Color(0xFF0369A1),
            ),
          ],
        ],
      ),
    );
  }

  // =========================================================================
  // TAB D: PRESCRIPTIONS & MEDICAL RECORDS (AUTHORIZED PREVIEW & DOWNLOAD)
  // =========================================================================
  static Widget buildRecordsTab(BuildContext context, List<dynamic> records) {
    if (records.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: emptyCard(
          Icons.folder_open_rounded,
          'No Prescriptions or Medical Records',
          'No prescriptions, uploaded documents, or medical reports are saved for this patient yet.',
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: records.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, index) {
        final rec = records[index] is Map ? Map<String, dynamic>.from(records[index]) : <String, dynamic>{};
        final id = (rec['id'] ?? '').toString().trim();
        final title = (rec['title'] ?? rec['diagnosis'] ?? 'Medical Record').toString().trim();
        final category = (rec['category'] ?? 'Document').toString().trim();
        final doctorName = (rec['doctorName'] ?? '').toString().trim();
        final specialty = (rec['doctorSpecialty'] ?? rec['specialty'] ?? '').toString().trim();
        final clinicName = (rec['clinicName'] ?? '').toString().trim();
        final fileName = (rec['fileName'] ?? '').toString().trim();
        final storageKey = (rec['storageKey'] ?? '').toString().trim();
        final items = rec['items'] is List ? List<dynamic>.from(rec['items']) : <dynamic>[];
        final attachments = rec['attachments'] is List ? List<dynamic>.from(rec['attachments']) : <dynamic>[];
        final isRx = rec['type'] == 'prescription' || category.toLowerCase().contains('prescription') || items.isNotEmpty;

        return Container(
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
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (isRx ? const Color(0xFF012A58) : const Color(0xFF0369A1)).withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isRx ? Icons.medication_rounded : Icons.description_outlined,
                      size: 18,
                      color: isRx ? AppTheme.gsNavy : const Color(0xFF0369A1),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark), overflow: TextOverflow.ellipsis),
                        const SizedBox(height: 2),
                        Text(
                          '$category • ${formatDateTime(rec['uploadedAt'] ?? rec['date'])}',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  statusPill(isRx ? 'Prescription' : category),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  if (doctorName.isNotEmpty) _infoChip(Icons.medical_services_outlined, '$doctorName${specialty.isNotEmpty ? " ($specialty)" : ""}'),
                  if (clinicName.isNotEmpty) _infoChip(Icons.local_hospital_outlined, clinicName),
                  if (fileName.isNotEmpty) _infoChip(Icons.attach_file_rounded, fileName),
                  if (items.isNotEmpty) _infoChip(Icons.medication_liquid_rounded, '${items.length} medication item(s)'),
                  if (attachments.isNotEmpty) _infoChip(Icons.attachment_rounded, '${attachments.length} attachment(s)'),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _openRecordPreview(context, rec),
                    icon: const Icon(Icons.visibility_outlined, size: 15, color: AppTheme.gsNavy),
                    label: const Text('Preview Details', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsNavy)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      side: const BorderSide(color: AppTheme.gsNavy),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                  if (storageKey.isNotEmpty && id.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: () => _openAuthorizedFileDownload(context, id, title),
                      icon: const Icon(Icons.download_rounded, size: 15, color: Colors.white),
                      label: const Text('Authorized Download', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.gsNavy,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  static Future<void> _openAuthorizedFileDownload(BuildContext context, String recordId, String title) async {
    final messenger = ScaffoldMessenger.of(context);
    final res = await ApiService().fetchRecordFileAccess(recordId);
    final signedUrl = (res['signedUrl'] ?? '').toString().trim();
    if (res['success'] == true && signedUrl.isNotEmpty) {
      final uri = Uri.tryParse(signedUrl);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text((res['message'] ?? 'Unable to generate authorized download link for $title.').toString()),
        backgroundColor: const Color(0xFFB91C1C),
      ),
    );
  }

  static void _openRecordPreview(BuildContext context, Map<String, dynamic> rec) {
    final items = rec['items'] is List ? List<dynamic>.from(rec['items']) : <dynamic>[];
    final diagnosis = (rec['diagnosis'] ?? rec['title'] ?? 'Medical Record').toString().trim();
    final symptoms = (rec['symptoms'] ?? '').toString().trim();
    final treatment = (rec['treatment'] ?? rec['description'] ?? '').toString().trim();
    final instructions = (rec['instructions'] ?? '').toString().trim();
    final followUp = (rec['followUpDate'] ?? '').toString().trim();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(diagnosis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.gsNavy)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Category: ${rec['category'] ?? 'Record'}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              Text('Date: ${formatDateTime(rec['uploadedAt'] ?? rec['date'])}', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              if ((rec['doctorName'] ?? '').toString().isNotEmpty)
                Text('Doctor: ${rec['doctorName']}', style: const TextStyle(fontSize: 12.5)),
              if (symptoms.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Symptoms', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                Text(symptoms, style: const TextStyle(fontSize: 12.5)),
              ],
              if (treatment.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text('Treatment / Notes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                Text(treatment, style: const TextStyle(fontSize: 12.5)),
              ],
              if (instructions.isNotEmpty && instructions != treatment) ...[
                const SizedBox(height: 8),
                const Text('Instructions', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                Text(instructions, style: const TextStyle(fontSize: 12.5)),
              ],
              if (followUp.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text('Follow-up Date: ${formatDateOnly(followUp)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.gsNavy)),
              ],
              if (items.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Prescribed Medications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
                const SizedBox(height: 4),
                ...items.map((item) {
                  if (item is Map) {
                    final name = (item['name'] ?? item['medicine'] ?? item['drug'] ?? 'Medication').toString();
                    final dosage = (item['dosage'] ?? item['dose'] ?? '').toString();
                    final freq = (item['frequency'] ?? item['timing'] ?? '').toString();
                    final dur = (item['duration'] ?? '').toString();
                    final details = [dosage, freq, dur].where((s) => s.trim().isNotEmpty).join(' • ');
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $name${details.isNotEmpty ? " ($details)" : ""}', style: const TextStyle(fontSize: 12.5)),
                    );
                  }
                  return Text('• $item', style: const TextStyle(fontSize: 12.5));
                }),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Close')),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB E: CONSULTATION HISTORY
  // =========================================================================
  static Widget buildConsultationsTab({
    required List<dynamic> problemRequests,
    required List<dynamic> consultationRecords,
  }) {
    if (problemRequests.isEmpty && consultationRecords.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: emptyCard(
          Icons.medical_information_outlined,
          'No Consultation History',
          'No symptom submissions, admin reviews, or completed doctor consultations are recorded for this patient yet.',
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeading('Symptom Submissions & Admin Review (${problemRequests.length})', Icons.assignment_outlined),
          const SizedBox(height: 8),
          if (problemRequests.isEmpty)
            emptyCard(Icons.inbox_outlined, 'No Symptom Submissions', 'Patient has not submitted any symptom or triage requests.')
          else
            ...problemRequests.map((raw) {
              final r = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
              final cat = (r['problemCategory'] ?? 'General Consultation').toString().trim();
              final desc = (r['problemDescription'] ?? '').toString().trim();
              final sym = (r['symptoms'] ?? '').toString().trim();
              final status = (r['adminReviewStatus'] ?? r['status'] ?? 'PENDING_ADMIN_REVIEW').toString().trim();
              final adminNotes = (r['adminNotes'] ?? '').toString().trim();
              final assignedDoc = (r['assignedDoctorName'] ?? '').toString().trim();
              final coordStage = (r['coordinatorStatus'] ?? '').toString().trim();
              return Container(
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
                        Expanded(
                          child: Text(cat, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.textDark), overflow: TextOverflow.ellipsis),
                        ),
                        const SizedBox(width: 8),
                        statusPill(status),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text('Submitted: ${formatDateTime(r['createdAt'])}', style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(desc, style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark)),
                    ],
                    if (sym.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Symptoms: $sym', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                    ],
                    if (adminNotes.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8)),
                        child: Text('Admin Notes: $adminNotes', style: const TextStyle(fontSize: 12, color: AppTheme.gsNavy)),
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      children: [
                        if (assignedDoc.isNotEmpty) _infoChip(Icons.medical_services_outlined, 'Assigned: $assignedDoc'),
                        if (coordStage.isNotEmpty) _infoChip(Icons.support_agent_rounded, 'Coordinator: $coordStage'),
                      ],
                    ),
                  ],
                ),
              );
            }),
          const SizedBox(height: 18),
          _sectionHeading('Doctor Consultation Records (${consultationRecords.length})', Icons.medical_information_rounded),
          const SizedBox(height: 8),
          if (consultationRecords.isEmpty)
            emptyCard(Icons.notes_outlined, 'No Completed Clinical Records', 'Doctor diagnoses, treatment notes, and follow-up dates will appear here once consultations are completed.')
          else
            ...consultationRecords.map((raw) {
              final c = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
              final diagnosis = (c['diagnosis'] ?? 'Consultation').toString().trim();
              final doctorName = (c['doctorName'] ?? '').toString().trim();
              final symptoms = (c['symptoms'] ?? '').toString().trim();
              final treatment = (c['treatment'] ?? '').toString().trim();
              final followUp = (c['followUpDate'] ?? '').toString().trim();
              final rxCount = int.tryParse((c['prescriptionsCount'] ?? '0').toString()) ?? 0;

              return Container(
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
                        Expanded(
                          child: Text(diagnosis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.gsNavy), overflow: TextOverflow.ellipsis),
                        ),
                        Text(formatDateOnly(c['date']), style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted)),
                      ],
                    ),
                    if (doctorName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Doctor: $doctorName', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                    ],
                    if (symptoms.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Symptoms: $symptoms', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                    ],
                    if (treatment.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text('Treatment: $treatment', style: const TextStyle(fontSize: 12.5, color: AppTheme.textDark)),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (followUp.isNotEmpty)
                          _flagTag('Follow-up: ${formatDateOnly(followUp)}', const Color(0xFFE0F2FE), const Color(0xFF0369A1)),
                        if (rxCount > 0)
                          _flagTag('$rxCount Medication(s) Prescribed', const Color(0xFFDCFCE7), const Color(0xFF15803D)),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB F: ASSIGNMENT HISTORY (DATABASE-PERSISTED)
  // =========================================================================
  static Widget buildAssignmentHistoryTab({
    required List<dynamic> assignments,
    VoidCallback? onOpenFullDialog,
  }) {
    if (assignments.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: emptyCard(
          Icons.swap_horiz_rounded,
          'No Assignment History Recorded',
          'Doctor assignments and reassignments saved to the database will appear here chronologically.',
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: assignments.length + (onOpenFullDialog != null ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (context, idx) {
        if (onOpenFullDialog != null && idx == 0) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Persisted Assignment Audit (${assignments.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark),
              ),
              TextButton.icon(
                onPressed: onOpenFullDialog,
                icon: const Icon(Icons.open_in_new_rounded, size: 15, color: AppTheme.gsNavy),
                label: const Text('Audit Modal', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.gsNavy)),
              ),
            ],
          );
        }
        final itemIndex = onOpenFullDialog != null ? idx - 1 : idx;
        final h = assignments[itemIndex] is Map ? Map<String, dynamic>.from(assignments[itemIndex]) : <String, dynamic>{};
        final newDoc = (h['doctorName'] ?? 'Assigned Doctor').toString().trim();
        final prevDoc = (h['previousDoctorName'] ?? '').toString().trim();
        final assignedBy = (h['assignedByName'] ?? 'System').toString().trim();
        final assignedByRole = (h['assignedByRole'] ?? '').toString().trim();
        final source = (h['assignmentSource'] ?? '').toString().trim();
        final reason = (h['reason'] ?? '').toString().trim();
        final status = (h['status'] ?? 'ASSIGNED').toString().trim();

        return Container(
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
                  Expanded(
                    child: Text(
                      prevDoc.isNotEmpty ? '$prevDoc → $newDoc' : 'Assigned to $newDoc',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: AppTheme.gsNavy),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  statusPill(status),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 12,
                runSpacing: 6,
                children: [
                  _infoChip(Icons.person_outline, 'Assigned By: $assignedBy${assignedByRole.isNotEmpty ? " ($assignedByRole)" : ""}'),
                  _infoChip(Icons.schedule_rounded, formatDateTime(h['createdAt'])),
                  if (source.isNotEmpty) _infoChip(Icons.source_outlined, source.replaceAll('_', ' ')),
                ],
              ),
              if (reason.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('Reason: $reason', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ],
          ),
        );
      },
    );
  }

  // =========================================================================
  // TAB G: CHRONOLOGICAL PATIENT ACTIVITY TIMELINE
  // =========================================================================
  static Widget buildActivityTimelineTab({
    required List<dynamic> timeline,
    required List<dynamic> unavailableHistoricalInfo,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (timeline.isEmpty)
            emptyCard(
              Icons.timeline_rounded,
              'No Recorded Activities Yet',
              'Real chronological patient events will appear here as actions occur.',
            )
          else
            ...List.generate(timeline.length, (i) {
              final ev = timeline[i] is Map ? Map<String, dynamic>.from(timeline[i]) : <String, dynamic>{};
              final type = (ev['type'] ?? '').toString().trim().toUpperCase();
              final title = (ev['title'] ?? 'Activity').toString().trim();
              final desc = (ev['description'] ?? '').toString().trim();
              final actor = (ev['actor'] ?? '').toString().trim();
              final status = (ev['status'] ?? '').toString().trim();
              final iconData = _timelineIcon(type);
              final isLast = i == timeline.length - 1;

              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: AppTheme.gsNavy.withValues(alpha: 0.1),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(iconData, size: 15, color: AppTheme.gsNavy),
                        ),
                        if (!isLast)
                          Expanded(
                            child: Container(width: 2, color: const Color(0xFFE2E8F0)),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark)),
                                ),
                                if (status.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  statusPill(status),
                                ],
                              ],
                            ),
                            if (desc.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(desc, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                            ],
                            const SizedBox(height: 6),
                            Text(
                              '${formatDateTime(ev['timestamp'])}${actor.isNotEmpty ? " • $actor" : ""}',
                              style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          if (unavailableHistoricalInfo.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: AppTheme.gsNavy),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Unavailable / Unlogged Historical Information',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: AppTheme.gsNavy),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ...unavailableHistoricalInfo.map(
                    (note) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text('• $note', style: const TextStyle(fontSize: 11.5, color: AppTheme.textMuted, height: 1.4)),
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

  static IconData _timelineIcon(String type) {
    switch (type) {
      case 'REGISTRATION':
        return Icons.person_add_alt_1_rounded;
      case 'PROFILE_UPDATE':
        return Icons.manage_accounts_rounded;
      case 'SYMPTOM_SUBMISSION':
        return Icons.assignment_outlined;
      case 'ADMIN_REVIEW':
        return Icons.verified_user_outlined;
      case 'DOCTOR_ASSIGNMENT':
      case 'DOCTOR_REASSIGNMENT':
        return Icons.swap_horiz_rounded;
      case 'APPOINTMENT_BOOKED':
        return Icons.calendar_month_rounded;
      case 'APPOINTMENT_CANCELLED':
        return Icons.event_busy_rounded;
      case 'CONSULTATION_COMPLETED':
        return Icons.check_circle_outline_rounded;
      case 'REFERRAL_CREATED':
      case 'REFERRAL_UPDATED':
        return Icons.share_rounded;
      case 'PRESCRIPTION_CREATED':
        return Icons.medication_rounded;
      case 'MEDICAL_RECORD_CREATED':
        return Icons.description_outlined;
      default:
        return Icons.history_rounded;
    }
  }

  static Widget _sectionHeading(String text, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.gsNavy),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: AppTheme.textDark),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  static Widget _infoChip(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13.5, color: AppTheme.textMuted),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppTheme.textDark),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  static Widget _flagTag(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}
