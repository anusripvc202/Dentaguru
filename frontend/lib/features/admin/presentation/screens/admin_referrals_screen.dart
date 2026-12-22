import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../../../core/widgets/referral_details_sheet.dart';

class AdminReferralsScreen extends StatefulWidget {
  const AdminReferralsScreen({super.key});

  @override
  State<AdminReferralsScreen> createState() => _AdminReferralsScreenState();
}

class _AdminReferralsScreenState extends State<AdminReferralsScreen> {
  final PatientProblemService _problemService = PatientProblemService();
  String _selectedStatus = 'All';
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();
  static const int _pageSize = 10;
  int _currentPage = 1;

  @override
  void initState() {
    super.initState();
    _problemService.addListener(_onServiceChanged);
    _problemService.syncAdminReferralsFromApi();
  }

  @override
  void dispose() {
    _problemService.removeListener(_onServiceChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  List<PatientReferral> _getFilteredReferrals() {
    final list = List<PatientReferral>.from(_problemService.getReferralsForCurrentRole())
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return list.where((r) {
      if (_selectedStatus != 'All' && r.status.toLowerCase() != _selectedStatus.toLowerCase()) {
        return false;
      }
      if (_searchQuery.trim().isNotEmpty) {
        final q = _searchQuery.toLowerCase().trim();
        final matchId = r.id.toLowerCase().contains(q) ||
            r.displayReferralId.toLowerCase().contains(q) ||
            r.referralCode.toLowerCase().contains(q);
        final matchPatient = r.referredPatientName.toLowerCase().contains(q) ||
            r.referredPatientMobile.contains(q) ||
            r.referredPatientCity.toLowerCase().contains(q);
        final matchDoctor = r.doctorName.toLowerCase().contains(q) ||
            r.doctorSpecialty.toLowerCase().contains(q) ||
            r.doctorClinicName.toLowerCase().contains(q);
        final matchReferrer = r.referrerPatientName.toLowerCase().contains(q) ||
            r.referrerPatientPhone.contains(q);
        final matchComplaint = r.clinicalComplaint.toLowerCase().contains(q);
        if (!matchId && !matchPatient && !matchDoctor && !matchReferrer && !matchComplaint) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'accepted':
      case 'completed':
        return const Color(0xFF047857);
      case 'pending':
        return const Color(0xFFB45309);
      case 'contacted':
        return AppTheme.gsNavy;
      case 'rejected':
      case 'cancelled':
        return const Color(0xFFFE3434);
      default:
        return const Color(0xFF475569);
    }
  }

  Color _getStatusBg(String status) {
    switch (status.toLowerCase()) {
      case 'accepted':
      case 'completed':
        return const Color(0xFFECFDF5);
      case 'pending':
        return const Color(0xFFFEF3C7);
      case 'contacted':
        return const Color(0x14012A58);
      case 'rejected':
      case 'cancelled':
        return const Color(0x14FE3434);
      default:
        return const Color(0xFFF1F5F9);
    }
  }

  String _formatDate(DateTime dt) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${dt.day} ${months[dt.month - 1]}, ${dt.year}';
  }

  String _formatDateTime(DateTime dt) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '${_formatDate(dt)} • $h:$m $ampm';
  }

  void _showReferralDetailsSheet(BuildContext context, PatientReferral ref) {
    ReferralDetailsSheet.show(
      context: context,
      referral: ref,
      scrollKey: Key('admin_referral_details_sheet_${ref.id}'),
      isAdminView: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final allRefs = _problemService.getReferralsForCurrentRole();
    final filtered = _getFilteredReferrals();
    final pendingCount = allRefs.where((r) => r.status.toLowerCase() == 'pending').length;
    final acceptedCount = allRefs.where((r) => r.status.toLowerCase() == 'accepted' || r.status.toLowerCase() == 'completed').length;
    final rejectedCount = allRefs.where((r) => r.status.toLowerCase() == 'rejected' || r.status.toLowerCase() == 'cancelled').length;

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SafeArea(
        bottom: true,
        child: Column(
          children: [
            // Top Navigation Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
              child: Row(
                children: [
                  InkWell(
                    key: const Key('admin_referrals_back_button'),
                    onTap: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).pop();
                      } else {
                        context.go(_problemService.isSubAdminMode ? '/sub-admin' : '/admin');
                      }
                    },
                    borderRadius: BorderRadius.circular(22),
                    child: Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: const Center(
                        child: Icon(Icons.chevron_left_rounded, color: Color(0xFF0F172A), size: 28),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      'Referrals',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.refresh_rounded, color: AppTheme.gsNavy),
                    onPressed: () => _problemService.syncAdminReferralsFromApi(),
                  ),
                ],
              ),
            ),

            // Main Content
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _problemService.syncAdminReferralsFromApi(),
                child: Builder(
                  builder: (context) {
                    final totalPages = filtered.isEmpty
                        ? 1
                        : ((filtered.length - 1) ~/ _pageSize) + 1;
                    final safePage = _currentPage.clamp(1, totalPages);
                    final startIndex = (safePage - 1) * _pageSize;
                    final endIndex = (startIndex + _pageSize) > filtered.length
                        ? filtered.length
                        : (startIndex + _pageSize);
                    final paginatedReferrals = filtered.isEmpty
                        ? const <PatientReferral>[]
                        : filtered.sublist(startIndex, endIndex);

                    return ListView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  children: [
                    // Analytics Summary Cards
                    Row(
                      children: [
                        Expanded(child: _metricCard('Total', '${allRefs.length}', const Color(0xFF012A58))),
                        const SizedBox(width: 8),
                        Expanded(child: _metricCard('Pending', '$pendingCount', const Color(0xFFFE3434))),
                        const SizedBox(width: 8),
                        Expanded(child: _metricCard('Accepted', '$acceptedCount', const Color(0xFFFE3434))),
                        const SizedBox(width: 8),
                        Expanded(child: _metricCard('Rejected', '$rejectedCount', const Color(0xFFFE3434))),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Search input
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: TextField(
                        key: const Key('admin_referrals_search_input'),
                        controller: _searchCtrl,
                        onChanged: (val) => setState(() {
                          _searchQuery = val;
                          _currentPage = 1;
                        }),
                        decoration: InputDecoration(
                          hintText: 'Search by referral ID, patient, doctor, or city...',
                          hintStyle: const TextStyle(fontSize: 14, color: Color(0xFF94A3B8)),
                          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF64748B), size: 20),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear_rounded, size: 18),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {
                                      _searchQuery = '';
                                      _currentPage = 1;
                                    });
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Filter chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ['All', 'Pending', 'Accepted', 'Rejected'].map((status) {
                          final isSelected = _selectedStatus == status;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: FilterChip(
                              label: Text(status),
                              selected: isSelected,
                              selectedColor: AppTheme.gsNavy,
                              checkmarkColor: Colors.white,
                              labelStyle: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: isSelected ? Colors.white : const Color(0xFF475569),
                              ),
                              backgroundColor: Colors.white,
                              side: BorderSide(
                                color: isSelected ? AppTheme.gsNavy : const Color(0xFFE2E8F0),
                              ),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              onSelected: (_) => setState(() {
                                _selectedStatus = status;
                                _currentPage = 1;
                              }),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Referral Cards or Clean Empty State
                    if (filtered.isEmpty)
                      Container(
                        key: const Key('admin_referrals_empty_view'),
                        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF1F5F9),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.folder_open_rounded, size: 32, color: Color(0xFF94A3B8)),
                            ),
                            const SizedBox(height: 14),
                            const Text(
                              'No referral records found',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF0F172A),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _searchQuery.isNotEmpty || _selectedStatus != 'All'
                                  ? 'Try adjusting your search query or status filter.'
                                  : 'Referrals will appear here when specialist cases are assigned.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      ...paginatedReferrals.map((ref) => _buildReferralCard(ref)),
                      if (totalPages > 1)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Wrap(
                            key: const Key('admin_referrals_pagination_bar'),
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              Text(
                                'Showing ${startIndex + 1}–$endIndex of ${filtered.length}',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton.icon(
                                    key: const Key('admin_referrals_prev_page_btn'),
                                    onPressed: safePage > 1 ? () => setState(() => _currentPage = safePage - 1) : null,
                                    icon: const Icon(Icons.chevron_left_rounded, size: 18),
                                    label: const Text('Prev'),
                                  ),
                                  Text(
                                    'Page $safePage of $totalPages',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                                  ),
                                  TextButton.icon(
                                    key: const Key('admin_referrals_next_page_btn'),
                                    onPressed: safePage < totalPages ? () => setState(() => _currentPage = safePage + 1) : null,
                                    icon: const Icon(Icons.chevron_right_rounded, size: 18),
                                    label: const Text('Next'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],

                    const SizedBox(height: 24),
                    const Center(
                      child: GsHealthLogo(height: 56, alignment: Alignment.center),
                    ),
                    const SizedBox(height: 24),
                  ],
                );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricCard(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }

  Widget _buildReferralCard(PatientReferral ref) {
    final statusColor = _getStatusColor(ref.status);
    final statusBg = _getStatusBg(ref.status);
    final referringDoc = ref.referrerPatientName.trim().isNotEmpty
        ? ref.referrerPatientName.trim()
        : 'Referring Patient';
    final referredDoc = ref.doctorName.trim().isNotEmpty
        ? ref.doctorName.trim()
        : (ref.requiredSpecialist.trim().isNotEmpty ? ref.requiredSpecialist.trim() : 'Specialist');

    return Container(
      key: Key('admin_referral_card_${ref.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: () => _showReferralDetailsSheet(context, ref),
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(16),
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
                          ref.referredPatientName,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Referral ID: ${ref.displayReferralId}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                        if (ref.referredPatientMobile.isNotEmpty || ref.referredPatientEmail.isNotEmpty || ref.referredPatientCity.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            [
                              if (ref.referredPatientMobile.isNotEmpty) ref.referredPatientMobile,
                              if (ref.referredPatientEmail.isNotEmpty) ref.referredPatientEmail,
                              if (ref.referredPatientCity.isNotEmpty && ref.referredPatientCity.toLowerCase() != 'not specified')
                                ref.referredPatientCity,
                            ].join(' · '),
                            style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      ref.status.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: statusColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.person_pin_rounded, size: 15, color: Color(0xFF64748B)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Referring: $referringDoc',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.medical_services_outlined, size: 15, color: Color(0xFF64748B)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Referred Doctor: $referredDoc${ref.doctorSpecialty.isNotEmpty ? " (${ref.doctorSpecialty})" : ""}',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (ref.effectiveDestinationClinicName.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.local_hospital_outlined, size: 15, color: Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Receiving Clinic: ${ref.effectiveDestinationClinicName}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF334155)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              if (ref.isAcceptedLifecycle && ref.effectiveAcceptedByDoctorName.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.verified_rounded, size: 15, color: Color(0xFF047857)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Accepted By: ${ref.effectiveAcceptedByDoctorName}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF047857)),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              if (ref.hasPreferredSlot || ref.effectiveAppointmentDate.isNotEmpty) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.schedule_rounded, size: 15, color: AppTheme.gsNavy),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${ref.isAcceptedLifecycle ? 'Appointment' : 'Preferred Slot'}: ${ref.hasPreferredSlot ? ref.displayPreferredSlot : '${ref.effectiveAppointmentDate} • ${ref.effectiveAppointmentTime} (${ref.effectiveConsultationMode})'}'
                        '${ref.appointmentStatus.isNotEmpty ? ' • ${ref.appointmentStatus}' : ''}',
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              if (ref.appointmentId != null && ref.appointmentId!.trim().isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  'Appointment ID: ${ref.appointmentId!.trim()} · Referral ID: ${ref.displayReferralId}',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  overflow: TextOverflow.ellipsis,
                ),
              ] else ...[
                const SizedBox(height: 3),
                Text(
                  'Referral ID: ${ref.displayReferralId}',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.chat_outlined, size: 12, color: AppTheme.gsNavy),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            'WhatsApp: ${ref.displayWhatsAppStatusLabel}',
                            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (ref.effectiveWhatsAppRecipient.isNotEmpty)
                    Text(
                      'Recipient: ${ref.effectiveWhatsAppRecipient}',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                    ),
                  if (ref.whatsappSentAt != null)
                    Text(
                      'Notified: ${_formatDateTime(ref.whatsappSentAt!)}',
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                    ),
                ],
              ),
              if (ref.whatsappApiResponse.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  'API Response: ${ref.whatsappApiResponse.trim()}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (ref.effectiveWhatsAppFailureReason.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  'Failure Reason: ${ref.effectiveWhatsAppFailureReason}',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.gsRed),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (ref.clinicalComplaint.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.notes_rounded, size: 15, color: Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        ref.clinicalComplaint,
                        style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    _formatDate(ref.createdAt),
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8), fontWeight: FontWeight.w500),
                  ),
                  const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'View details',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.gsNavy),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 16, color: AppTheme.gsNavy),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
