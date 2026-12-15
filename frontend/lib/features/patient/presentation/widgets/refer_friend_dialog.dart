import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/models/referral_model.dart';

class ReferFriendDialog extends StatefulWidget {
  final PatientProblemService patientService;

  const ReferFriendDialog({
    super.key,
    required this.patientService,
  });

  static Future<void> show(BuildContext context, PatientProblemService service) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => PatientLocaleScope(child: ReferFriendDialog(patientService: service)),
    );
  }

  @override
  State<ReferFriendDialog> createState() => _ReferFriendDialogState();
}

class _ReferFriendDialogState extends State<ReferFriendDialog> {
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadReferralData();
  }

  Future<void> _loadReferralData() async {
    await widget.patientService.syncReferralsFromApi();
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  String _getReferralMessage(String code, String link) {
    return 'Join GS HEALTH to easily connect with verified doctors and specialists, book consultations, manage appointments, and access your healthcare digitally.\n\n👉 Register here: $link\nUse Referral Code: $code';
  }

  Future<void> _shareViaWhatsApp(String code, String link) async {
    final message = _getReferralMessage(code, link);
    final encoded = Uri.encodeComponent(message);
    final waUrl = Uri.parse('https://wa.me/?text=$encoded');
    try {
      if (await canLaunchUrl(waUrl)) {
        await launchUrl(waUrl, mode: LaunchMode.externalApplication);
      } else {
        final intentUrl = Uri.parse('whatsapp://send?text=$encoded');
        await launchUrl(intentUrl, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      _copyToClipboard(message, 'WhatsApp launch failed. Referral message copied to clipboard!');
    }
  }

  Future<void> _shareViaSms(String code, String link) async {
    final message = _getReferralMessage(code, link);
    final encoded = Uri.encodeComponent(message);
    final smsUri = Uri.parse('sms:?body=$encoded');
    try {
      if (await canLaunchUrl(smsUri)) {
        await launchUrl(smsUri, mode: LaunchMode.externalApplication);
      } else {
        _copyToClipboard(message, 'SMS launch failed. Referral message copied to clipboard!');
      }
    } catch (_) {
      _copyToClipboard(message, 'Referral message copied to clipboard!');
    }
  }

  void _copyToClipboard(String text, String successMessage) {
    Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(successMessage, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
            ],
          ),
          backgroundColor: const Color(0xFF012A58),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final screenWidth = MediaQuery.of(context).size.width;

    final referralCode = widget.patientService.myReferralCode;
    final referralLink = 'https://gshealth.app/register?ref=$referralCode';
    final stats = widget.patientService.myReferralStats;
    final referralsList = widget.patientService.myReferrals;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      backgroundColor: Colors.white,
      elevation: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: Container(
        constraints: BoxConstraints(
          maxWidth: 580,
          maxHeight: screenHeight * 0.90,
        ),
        padding: EdgeInsets.all(screenWidth < 400 ? 14 : 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── HEADER ROW ──
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFE3434), Color(0xFFFE3434)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFE3434).withValues(alpha: 0.25),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.group_add_rounded, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(PatientLocaleService().t('refer_friend_grow'),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.textDark),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(PatientLocaleService().t('refer_friend_subtitle'),
                        style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted, size: 22),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            const SizedBox(height: 12),

            // ── SCROLLABLE CONTENT ──
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      physics: const BouncingScrollPhysics(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // ── 1. REFERRAL CODE CARD ──
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0x14FE3434), Color(0x14FE3434)],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0x40FE3434), width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFE3434).withValues(alpha: 0.08),
                                  blurRadius: 10,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(PatientLocaleService().t('your_referral_code'),
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.1,
                                    color: Color(0xFFFE3434),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: const Color(0x40FE3434)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          referralCode,
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 2,
                                            color: Color(0xFFFE3434),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      InkWell(
                                        onTap: () => _copyToClipboard(referralCode, PatientLocaleService().t('link_copied')),
                                        child: const Icon(Icons.copy_rounded, size: 16, color: Color(0xFFFE3434)),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  referralLink,
                                  style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w500),
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // ── 2. SHARING ACTION BUTTONS ──
                          Row(
                            children: [
                              // WhatsApp
                              Expanded(
                                child: _buildShareButton(
                                  label: 'WhatsApp',
                                  icon: Icons.chat_rounded,
                                  color: const Color(0xFFFE3434),
                                  onTap: () => _shareViaWhatsApp(referralCode, referralLink),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // SMS
                              Expanded(
                                child: _buildShareButton(
                                  label: 'SMS Invite',
                                  icon: Icons.sms_rounded,
                                  color: const Color(0xFFFE3434),
                                  onTap: () => _shareViaSms(referralCode, referralLink),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // Copy Link
                              Expanded(
                                child: _buildShareButton(
                                  label: PatientLocaleService().t('copy_link'),
                                  icon: Icons.link_rounded,
                                  color: const Color(0xFFFE3434),
                                  onTap: () => _copyToClipboard(referralLink, PatientLocaleService().t('link_copied')),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // ── 3. REFERRAL METRICS SUMMARY (3 KPI CARDS) ──
                          Row(
                            children: [
                              const Icon(Icons.analytics_rounded, size: 16, color: AppTheme.primaryBlue),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(PatientLocaleService().t('my_referrals_summary'),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: _buildStatCard(
                                  title: PatientLocaleService().t('total_referred'),
                                  count: stats.totalReferred,
                                  color: const Color(0xFFFE3434),
                                  icon: Icons.group_rounded,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildStatCard(
                                  title: PatientLocaleService().t('registered_users'),
                                  count: stats.registered + stats.consultationBooked + stats.consultationsCompleted,
                                  color: const Color(0xFFFE3434),
                                  icon: Icons.how_to_reg_rounded,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _buildStatCard(
                                  title: PatientLocaleService().t('consultations'),
                                  count: stats.consultationsCompleted + stats.consultationBooked,
                                  color: const Color(0xFF012A58),
                                  icon: Icons.task_alt_rounded,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // ── 4. REFERRED FRIENDS LIST ──
                          Row(
                            children: [
                              const Icon(Icons.people_alt_rounded, size: 16, color: AppTheme.primaryBlue),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  PatientLocaleService().t('my_referrals'),
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${referralsList.length}',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.primaryBlue),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          if (referralsList.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: Column(
                                children: [
                                  const Icon(Icons.diversity_3_rounded, color: AppTheme.textMuted, size: 36),
                                  const SizedBox(height: 8),
                                  Text(PatientLocaleService().t('no_referrals_yet'),
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textDark),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    'Share your unique link via WhatsApp or SMS to invite family and friends to GS HEALTH.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                  ),
                                ],
                              ),
                            )
                          else
                            ...referralsList.map((ref) => _buildReferredFriendItem(ref)),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildShareButton({
    required String label,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withValues(alpha: 0.3)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatCard({
    required String title,
    required int count,
    required Color color,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: color, size: 15),
              Text(
                '$count',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            title,
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppTheme.textDark),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Widget _buildReferredFriendItem(ReferralItem ref) {
    final bool isCompleted = ref.status == 'CONSULTATION_COMPLETED';
    final bool isBooked = ref.status == 'CONSULTATION_BOOKED';

    final Color statusColor = isCompleted
        ? const Color(0xFF012A58)
        : (isBooked ? const Color(0xFFFE3434) : const Color(0xFF64748B));

    final String statusLabel = isCompleted
        ? 'Consultation Completed'
        : (isBooked ? 'Consultation Booked' : 'Registered');

    final dateStr = '${ref.createdAt.day}/${ref.createdAt.month}/${ref.createdAt.year}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: const Color(0xFFFE3434).withValues(alpha: 0.12),
            child: Text(
              ref.referredUserName.isNotEmpty ? ref.referredUserName[0].toUpperCase() : 'F',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFFFE3434)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ref.referredUserName,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5, color: AppTheme.textDark),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  'Joined $dateStr • ${ref.referredUserPhone}',
                  style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
                  overflow: TextOverflow.ellipsis,
                ),
                if (ref.assignedDoctorName != null && ref.assignedDoctorName!.isNotEmpty)
                  Text(
                    '👨‍⚕️ ${ref.assignedDoctorName}${ref.assignedClinicName != null ? " (${ref.assignedClinicName})" : ""}',
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF012A58)),
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: statusColor.withValues(alpha: 0.3)),
            ),
            child: Text(
              statusLabel,
              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.bold, color: statusColor),
            ),
          ),
        ],
      ),
    );
  }
}
