import 'package:flutter/material.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/theme/app_theme.dart';

class GsHealthAssignmentTimelineDialog extends StatefulWidget {
  final String patientId;
  final String patientName;

  const GsHealthAssignmentTimelineDialog({
    super.key,
    required this.patientId,
    required this.patientName,
  });

  static Future<void> show(
    BuildContext context, {
    required String patientId,
    required String patientName,
  }) {
    return showDialog(
      context: context,
      builder: (_) => GsHealthAssignmentTimelineDialog(
        patientId: patientId,
        patientName: patientName,
      ),
    );
  }

  @override
  State<GsHealthAssignmentTimelineDialog> createState() =>
      _GsHealthAssignmentTimelineDialogState();
}

class _GsHealthAssignmentTimelineDialogState
    extends State<GsHealthAssignmentTimelineDialog> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _timeline = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchTimeline();
  }

  Future<void> _fetchTimeline() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final list =
          await ApiService().fetchPatientAssignmentTimeline(widget.patientId);
      if (mounted) {
        final normalized = list
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
          ..sort((a, b) {
            final tA = DateTime.tryParse(
                    (a['created_at'] ?? a['timestamp'] ?? '').toString()) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            final tB = DateTime.tryParse(
                    (b['created_at'] ?? b['timestamp'] ?? '').toString()) ??
                DateTime.fromMillisecondsSinceEpoch(0);
            return tA.compareTo(tB); // Chronological oldest -> newest (1..N)
          });
        setState(() {
          _timeline = normalized;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Failed to load chronological timeline: $e';
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 660),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.history_edu_rounded,
                      color: AppTheme.gsNavy,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Patient Assignment Timeline',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textDark,
                          ),
                        ),
                        Text(
                          '${widget.patientName} • Chronological Audit Trail',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppTheme.textMedium,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded,
                        color: AppTheme.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1),
              const SizedBox(height: 16),

              // Body
              Flexible(
                child: _isLoading
                    ? const Center(
                        child: Padding(
                          padding: EdgeInsets.all(40),
                          child: CircularProgressIndicator(
                              color: AppTheme.gsNavy),
                        ),
                      )
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _error!,
                                style: const TextStyle(color: AppTheme.gsRed),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : _timeline.isEmpty
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(32),
                                  child: const Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.history_toggle_off_rounded,
                                          size: 46, color: AppTheme.textMuted),
                                      SizedBox(height: 10),
                                      Text(
                                        'No assignment history recorded for this patient yet.',
                                        style: TextStyle(
                                          color: AppTheme.textMedium,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        textAlign: TextAlign.center,
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                itemCount: _timeline.length,
                                itemBuilder: (context, index) {
                                  final event = _timeline[index];
                                  final isLatest =
                                      index == _timeline.length - 1;
                                  final source =
                                      (event['assignment_source'] ?? '')
                                          .toString();
                                  final prevDoc =
                                      (event['previous_doctor_name'] ??
                                              event['previous_dentist_name'] ??
                                              '')
                                          .toString()
                                          .trim();
                                  final doctorName = (event['doctor_name'] ??
                                          event['dentist_name'] ??
                                          'Dr. Specialist')
                                      .toString()
                                      .trim();
                                  final specialty =
                                      (event['doctor_specialty'] ?? '')
                                          .toString()
                                          .trim();
                                  final clinic = (event['clinic_name'] ?? '')
                                      .toString()
                                      .trim();
                                  final assignedBy =
                                      (event['assigned_by_name'] ?? 'System')
                                          .toString()
                                          .trim();
                                  final reason = (event['assignment_reason'] ??
                                          event['reason'] ??
                                          '')
                                      .toString()
                                      .trim();
                                  final district =
                                      (event['district_name'] ?? '')
                                          .toString()
                                          .trim();
                                  final problemCategory =
                                      (event['problem_category'] ?? '')
                                          .toString()
                                          .trim();
                                  final timestamp =
                                      (event['created_at'] ??
                                              event['timestamp'] ??
                                              '')
                                          .toString()
                                          .trim();
                                  final stepNumber = index + 1;

                                  return Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Column(
                                        children: [
                                          Container(
                                            width: 28,
                                            height: 28,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: isLatest
                                                  ? const Color(0xFF16A34A)
                                                  : AppTheme.gsNavy,
                                            ),
                                            child: Text(
                                              '$stepNumber',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                          if (!isLatest)
                                            Container(
                                              width: 2,
                                              height: 82,
                                              color: AppTheme.softBlueBorder,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Container(
                                          margin:
                                              const EdgeInsets.only(bottom: 14),
                                          padding: const EdgeInsets.all(14),
                                          decoration: BoxDecoration(
                                            color: isLatest
                                                ? const Color(0xFFF0FDF4)
                                                : AppTheme.softBlueBg,
                                            borderRadius:
                                                BorderRadius.circular(14),
                                            border: Border.all(
                                              color: isLatest
                                                  ? const Color(0xFF86EFAC)
                                                  : AppTheme.softBlueBorder,
                                            ),
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Wrap(
                                                spacing: 8,
                                                runSpacing: 6,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: isLatest
                                                          ? const Color(
                                                              0xFFDCFCE7)
                                                          : const Color(
                                                              0xFFE2E8F0),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                    ),
                                                    child: Text(
                                                      isLatest
                                                          ? 'Latest Assignment'
                                                          : 'Superseded (Read-only)',
                                                      style: TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: isLatest
                                                            ? const Color(
                                                                0xFF15803D)
                                                            : AppTheme
                                                                .textMedium,
                                                      ),
                                                    ),
                                                  ),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 8,
                                                      vertical: 3,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: AppTheme.gsNavy
                                                          .withValues(
                                                              alpha: 0.08),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                    ),
                                                    child: Text(
                                                      _formatSource(source),
                                                      style: const TextStyle(
                                                        fontSize: 10.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: AppTheme.gsNavy,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 8),
                                              Text(
                                                prevDoc.isNotEmpty
                                                    ? '$prevDoc → $doctorName'
                                                    : doctorName,
                                                style: const TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppTheme.textDark,
                                                ),
                                              ),
                                              if (specialty.isNotEmpty ||
                                                  clinic.isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                          top: 2),
                                                  child: Text(
                                                    [
                                                      if (specialty.isNotEmpty)
                                                        specialty,
                                                      if (clinic.isNotEmpty)
                                                        clinic,
                                                    ].join(' • '),
                                                    style: const TextStyle(
                                                      fontSize: 12,
                                                      color:
                                                          AppTheme.textMedium,
                                                    ),
                                                  ),
                                                ),
                                              const SizedBox(height: 6),
                                              Wrap(
                                                spacing: 12,
                                                runSpacing: 4,
                                                children: [
                                                  Text(
                                                    'Date: ${_formatDate(timestamp)}',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color:
                                                          AppTheme.textMedium,
                                                    ),
                                                  ),
                                                  Text(
                                                    'By: $assignedBy',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color:
                                                          AppTheme.textMedium,
                                                    ),
                                                  ),
                                                  if (district.isNotEmpty &&
                                                      district.toLowerCase() !=
                                                          'unknown')
                                                    Text(
                                                      'District: $district',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            AppTheme.textMedium,
                                                      ),
                                                    ),
                                                  if (problemCategory
                                                      .isNotEmpty)
                                                    Text(
                                                      'Request: $problemCategory',
                                                      style: const TextStyle(
                                                        fontSize: 11,
                                                        color:
                                                            AppTheme.textMedium,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                              if (reason.isNotEmpty) ...[
                                                const SizedBox(height: 6),
                                                Text(
                                                  'Reason: $reason',
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color: AppTheme.textDark,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.gsNavy,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text('Close Timeline'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatSource(String source) {
    switch (source) {
      case 'PATIENT_DIRECT_BOOKING':
        return 'Direct Booking';
      case 'MAIN_ADMIN_ASSIGNMENT':
        return 'Main Admin Assigned';
      case 'SUB_ADMIN_ASSIGNMENT':
        return 'Coordinator Assigned';
      default:
        return source.isEmpty ? 'Assignment Event' : source;
    }
  }

  String _formatDate(String raw) {
    if (raw.isEmpty) return 'Recorded';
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
