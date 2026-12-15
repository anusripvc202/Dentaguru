import 'package:flutter/material.dart';

import '../../../../core/constants/app_share_config.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/services/app_share_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Compact, responsive "Share App" section placed immediately below
/// "Refer a friend" in the GS Health Patient Profile screen, and reused
/// inside the Doctor Dashboard Share App flow.
///
/// Displays three separate social sharing buttons (WhatsApp, Instagram, Facebook)
/// with recognizable brand icons, plus Copy Link and optional Native Share Sheet.
/// Contains zero patient or doctor personal data.
class ShareAppSection extends StatefulWidget {
  final String? promotionalMessageOverride;
  final String subtitle;
  final bool showMoreAppsNativeShareButton;
  final Key sectionKey;

  const ShareAppSection({
    super.key,
    this.promotionalMessageOverride,
    this.subtitle = 'Share GS Health with family & friends',
    this.showMoreAppsNativeShareButton = false,
    this.sectionKey = const Key('profile_share_app_section'),
  });

  /// Doctor Dashboard Share App entry point:
  /// 1. Tries native OS share sheet (Android `ACTION_SEND`) or Web Share API (`navigator.share`) first.
  /// 2. Falls back cleanly to a responsive modal bottom sheet with WhatsApp, Instagram,
  ///    Facebook, Share Sheet retry, and Copy Link options when native sharing is unavailable.
  static Future<void> openDoctorShareApp(BuildContext context) async {
    final nativeResult = await AppShareService.openNativeShareSheet(
      promotionalMessageOverride: AppShareConfig.doctorPromotionalMessage,
    );
    if (!context.mounted) return;

    if (nativeResult.status == AppShareOutcomeStatus.openedNativeShareSheet) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(nativeResult.message),
          backgroundColor: AppTheme.gsNavy,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: AppShareConfig.doctorPromotionalMessage,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: SingleChildScrollView(
            key: const Key('doctor_share_app_sheet'),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text((PatientLocaleScope.maybeOf(context)?.t('share_gs_health_app') ?? 'Share GS Health App'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('doctor_share_app_sheet_close_btn'),
                      onPressed: () => Navigator.of(sheetCtx).pop(),
                      icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: SelectableText(
                    shareText,
                    key: const Key('doctor_share_app_preview_text'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textDark,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const ShareAppSection(
                  promotionalMessageOverride: AppShareConfig.doctorPromotionalMessage,
                  subtitle: 'Share via WhatsApp, Instagram, Facebook or copy link',
                  showMoreAppsNativeShareButton: true,
                  sectionKey: Key('doctor_share_app_options_section'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Clinic Profile Share App entry point:
  /// 1. Tries native OS share sheet (Android `ACTION_SEND`) or Web Share API (`navigator.share`) first.
  /// 2. Falls back cleanly to a responsive modal bottom sheet with WhatsApp, Instagram,
  ///    Facebook, native share sheet retry, and Copy Link options when native sharing is unavailable.
  static Future<void> openClinicShareApp(BuildContext context) async {
    final nativeResult = await AppShareService.openNativeShareSheet(
      promotionalMessageOverride: AppShareConfig.clinicPromotionalMessage,
    );
    if (!context.mounted) return;

    if (nativeResult.status == AppShareOutcomeStatus.openedNativeShareSheet) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(nativeResult.message),
          backgroundColor: AppTheme.gsNavy,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: AppShareConfig.clinicPromotionalMessage,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: SingleChildScrollView(
            key: const Key('clinic_share_app_sheet'),
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text((PatientLocaleScope.maybeOf(context)?.t('share_gs_health_app') ?? 'Share GS Health App'),
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textDark,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('clinic_share_app_sheet_close_btn'),
                      onPressed: () => Navigator.of(sheetCtx).pop(),
                      icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: SelectableText(
                    shareText,
                    key: const Key('clinic_share_app_preview_text'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textDark,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                const ShareAppSection(
                  promotionalMessageOverride: AppShareConfig.clinicPromotionalMessage,
                  subtitle: 'Share via WhatsApp, Instagram, Facebook or copy link',
                  showMoreAppsNativeShareButton: true,
                  sectionKey: Key('clinic_share_app_options_section'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  State<ShareAppSection> createState() => _ShareAppSectionState();
}

class _ShareAppSectionState extends State<ShareAppSection> {
  bool _isBusy = false;

  String? get _messageOverride => widget.promotionalMessageOverride;

  void _showFeedback(String message, {bool isError = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? const Color(0xFFB91C1C) : AppTheme.gsNavy,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handleCopyLink() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final result = await AppShareService.copyShareLinkOrMessage(
        promotionalMessageOverride: _messageOverride,
      );
      _showFeedback(result.message, isError: !result.isSuccess);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleNativeShareTap() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final result = await AppShareService.openNativeShareSheet(
        promotionalMessageOverride: _messageOverride,
      );
      if (!mounted) return;
      if (result.isSuccess) {
        _showFeedback(result.message);
      } else {
        await _showFallbackDialog(
          channelName: 'More Apps',
          notice: result.message,
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleWhatsAppTap() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final result = await AppShareService.shareViaWhatsApp(
        promotionalMessageOverride: _messageOverride,
      );
      if (!mounted) return;
      if (result.status == AppShareOutcomeStatus.launchedApp) {
        _showFeedback(result.message);
      } else {
        await _showFallbackDialog(
          channelName: 'WhatsApp',
          notice: result.message,
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleInstagramTap() async {
    if (_isBusy) return;
    await _showInstagramShareDialog();
  }

  Future<void> _handleFacebookTap() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      final result = await AppShareService.shareViaFacebook(
        promotionalMessageOverride: _messageOverride,
      );
      if (!mounted) return;
      if (result.status == AppShareOutcomeStatus.launchedApp) {
        _showFeedback(result.message);
      } else {
        await _showFallbackDialog(
          channelName: 'Facebook',
          notice: result.message,
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _showInstagramShareDialog() async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: _messageOverride,
    );
    final hasLink = AppShareConfig.hasVerifiedDownloadLink;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        bool working = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              key: const Key('share_instagram_dialog'),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              title: Row(
                children: [
                  const _SocialBrandBadge(channel: ShareSocialChannel.instagram, size: 36),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Share on Instagram',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: working ? null : () => Navigator.of(dialogCtx).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Instagram does not support pre-filling links directly. Copy the promotional message below and paste it into your Instagram Story, Bio, or Direct Message — or use your device\'s Share Sheet.',
                      style: TextStyle(
                        fontSize: 13,
                        color: Color(0xFF475569),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: SelectableText(
                        shareText,
                        key: const Key('instagram_ready_message_text'),
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textDark,
                          height: 1.45,
                        ),
                      ),
                    ),
                    if (!hasLink) ...[
                      const SizedBox(height: 8),
                      const Text(
                        'Note: Official store link will appear automatically once configured for this release.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                      ),
                    ],
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        key: const Key('instagram_copy_and_open_btn'),
                        onPressed: working
                            ? null
                            : () async {
                                setDialogState(() => working = true);
                                final res = await AppShareService.copyAndOpenInstagram(
                                  promotionalMessageOverride: _messageOverride,
                                );
                                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                                _showFeedback(res.message, isError: !res.isSuccess);
                              },
                        icon: const Icon(Icons.open_in_new_rounded, size: 18),
                        label: const Text(
                          'Copy Message & Open Instagram',
                          overflow: TextOverflow.ellipsis,
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFDD2A7B),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('instagram_native_share_btn'),
                            onPressed: working
                                ? null
                                : () async {
                                    setDialogState(() => working = true);
                                    final res = await AppShareService.openNativeShareSheet(
                                      promotionalMessageOverride: _messageOverride,
                                    );
                                    if (res.isSuccess) {
                                      if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                                      _showFeedback(res.message);
                                    } else {
                                      if (ctx.mounted) setDialogState(() => working = false);
                                      _showFeedback(res.message, isError: true);
                                    }
                                  },
                            icon: const Icon(Icons.ios_share_rounded, size: 16),
                            label: const Text('Share Sheet', overflow: TextOverflow.ellipsis),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('instagram_copy_only_btn'),
                            onPressed: working
                                ? null
                                : () async {
                                    setDialogState(() => working = true);
                                    final res = await AppShareService.copyShareLinkOrMessage(
                                      includeMessage: true,
                                      promotionalMessageOverride: _messageOverride,
                                    );
                                    if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                                    _showFeedback(res.message, isError: !res.isSuccess);
                                  },
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: Text((PatientLocaleScope.maybeOf(context)?.t('copy_text') ?? 'Copy Text'), overflow: TextOverflow.ellipsis),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showFallbackDialog({
    required String channelName,
    required String notice,
  }) async {
    final shareText = AppShareConfig.buildShareText(
      promotionalMessageOverride: _messageOverride,
    );
    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          key: const Key('share_app_fallback_dialog'),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(Icons.share_rounded, color: AppTheme.gsNavy, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Share GS Health ($channelName)',
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                  maxLines: 1,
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
                  notice,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF475569),
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: SelectableText(
                    shareText,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textDark,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: Text((PatientLocaleScope.maybeOf(context)?.t('close') ?? 'Close')),
            ),
            OutlinedButton.icon(
              key: const Key('share_fallback_native_btn'),
              onPressed: () async {
                final res = await AppShareService.openNativeShareSheet(
                  promotionalMessageOverride: _messageOverride,
                );
                if (res.isSuccess && dialogCtx.mounted) {
                  Navigator.of(dialogCtx).pop();
                }
                _showFeedback(res.message, isError: !res.isSuccess);
              },
              icon: const Icon(Icons.ios_share_rounded, size: 16),
              label: const Text('Share Sheet'),
            ),
            ElevatedButton.icon(
              key: const Key('share_fallback_copy_btn'),
              onPressed: () async {
                final res = await AppShareService.copyShareLinkOrMessage(
                  includeMessage: !AppShareConfig.hasVerifiedDownloadLink,
                  promotionalMessageOverride: _messageOverride,
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showFeedback(res.message, isError: !res.isSuccess);
              },
              icon: const Icon(Icons.link_rounded, size: 16),
              label: Text((PatientLocaleScope.maybeOf(context)?.t('copy_link') ?? 'Copy Link')),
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

  @override
  Widget build(BuildContext context) {
    final l10n = PatientLocaleScope.maybeOf(context);
    final titleText = l10n != null ? l10n.t('share_app') : 'Share App';
    final subtitleText = (l10n != null && widget.subtitle == 'Share GS Health with family & friends')
        ? l10n.t('share_app_subtitle')
        : widget.subtitle;
    final copyLinkText = l10n != null ? l10n.t('copy_link') : 'Copy Link';

    return Container(
      key: widget.sectionKey,
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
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
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.share_rounded,
                  color: AppTheme.gsNavy,
                  size: 19,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titleText,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textDark,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Material(
                color: const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  key: const Key('share_app_copy_link_btn'),
                  onTap: _isBusy ? null : _handleCopyLink,
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.link_rounded, size: 15, color: AppTheme.gsNavy),
                        const SizedBox(width: 4),
                        Text(
                          copyLinkText,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _SocialShareOptionCard(
                  key: const Key('share_app_whatsapp_btn'),
                  channel: ShareSocialChannel.whatsapp,
                  label: 'WhatsApp',
                  tintColor: const Color(0xFFF0FDF4),
                  borderColor: const Color(0xFFBBF7D0),
                  onTap: _isBusy ? null : _handleWhatsAppTap,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SocialShareOptionCard(
                  key: const Key('share_app_instagram_btn'),
                  channel: ShareSocialChannel.instagram,
                  label: 'Instagram',
                  tintColor: const Color(0xFFFDF2F8),
                  borderColor: const Color(0xFFFBCFE8),
                  onTap: _isBusy ? null : _handleInstagramTap,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SocialShareOptionCard(
                  key: const Key('share_app_facebook_btn'),
                  channel: ShareSocialChannel.facebook,
                  label: 'Facebook',
                  tintColor: const Color(0xFFEFF6FF),
                  borderColor: const Color(0xFFBFDBFE),
                  onTap: _isBusy ? null : _handleFacebookTap,
                ),
              ),
            ],
          ),
          if (widget.showMoreAppsNativeShareButton) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('share_app_more_apps_btn'),
                onPressed: _isBusy ? null : _handleNativeShareTap,
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: Text((PatientLocaleScope.maybeOf(context)?.t('more_sharing_apps') ?? 'More Sharing Apps'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.gsNavy,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SocialShareOptionCard extends StatelessWidget {
  final ShareSocialChannel channel;
  final String label;
  final Color tintColor;
  final Color borderColor;
  final VoidCallback? onTap;

  const _SocialShareOptionCard({
    super.key,
    required this.channel,
    required this.label,
    required this.tintColor,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: tintColor,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SocialBrandBadge(channel: channel, size: 40),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Recognizable vector social brand icons (WhatsApp, Instagram, Facebook)
/// rendered cleanly with Flutter's CustomPainter so no external icon fonts are needed.
class _SocialBrandBadge extends StatelessWidget {
  final ShareSocialChannel channel;
  final double size;

  const _SocialBrandBadge({
    required this.channel,
    this.size = 40,
  });

  @override
  Widget build(BuildContext context) {
    BoxDecoration decoration;
    switch (channel) {
      case ShareSocialChannel.whatsapp:
        decoration = BoxDecoration(
          color: const Color(0xFF25D366),
          borderRadius: BorderRadius.circular(size * 0.3),
        );
        break;
      case ShareSocialChannel.instagram:
        decoration = BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [
              Color(0xFFFEDA75),
              Color(0xFFFA7E1E),
              Color(0xFFD62976),
              Color(0xFF962FBF),
              Color(0xFF4F5BD5),
            ],
          ),
          borderRadius: BorderRadius.circular(size * 0.3),
        );
        break;
      case ShareSocialChannel.facebook:
        decoration = BoxDecoration(
          color: const Color(0xFF1877F2),
          borderRadius: BorderRadius.circular(size * 0.3),
        );
        break;
    }

    return Container(
      width: size,
      height: size,
      decoration: decoration,
      alignment: Alignment.center,
      child: CustomPaint(
        size: Size(size * 0.58, size * 0.58),
        painter: _SocialGlyphPainter(channel),
      ),
    );
  }
}

class _SocialGlyphPainter extends CustomPainter {
  final ShareSocialChannel channel;

  const _SocialGlyphPainter(this.channel);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    switch (channel) {
      case ShareSocialChannel.whatsapp:
        // Recognizable WhatsApp chat bubble ring + handset glyph
        final stroke = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.11
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

        final center = Offset(w * 0.52, h * 0.48);
        final radius = w * 0.42;
        final bubblePath = Path()
          ..addArc(
            Rect.fromCircle(center: center, radius: radius),
            2.45,
            5.65,
          );
        // Speech tail at bottom-left
        bubblePath.lineTo(w * 0.10, h * 0.90);
        bubblePath.close();
        canvas.drawPath(bubblePath, stroke);

        // Phone handset inside bubble
        final phonePaint = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.115
          ..strokeCap = StrokeCap.round;
        final phonePath = Path()
          ..moveTo(w * 0.39, h * 0.34)
          ..quadraticBezierTo(w * 0.42, h * 0.56, w * 0.66, h * 0.61);
        canvas.drawPath(phonePath, phonePaint);
        break;

      case ShareSocialChannel.instagram:
        // Recognizable Instagram rounded-square camera outline + lens + flash dot
        final stroke = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.105;

        final outer = RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.08, h * 0.08, w * 0.84, h * 0.84),
          Radius.circular(w * 0.24),
        );
        canvas.drawRRect(outer, stroke);
        canvas.drawCircle(Offset(w * 0.5, h * 0.5), w * 0.21, stroke);

        final dotPaint = Paint()..color = Colors.white;
        canvas.drawCircle(Offset(w * 0.74, h * 0.26), w * 0.065, dotPaint);
        break;

      case ShareSocialChannel.facebook:
        // Recognizable Facebook bold 'f' glyph
        final fill = Paint()
          ..color = Colors.white
          ..style = PaintingStyle.fill;

        final path = Path()
          ..moveTo(w * 0.60, h * 0.96)
          ..lineTo(w * 0.60, h * 0.54)
          ..lineTo(w * 0.76, h * 0.54)
          ..lineTo(w * 0.79, h * 0.37)
          ..lineTo(w * 0.60, h * 0.37)
          ..lineTo(w * 0.60, h * 0.27)
          ..quadraticBezierTo(w * 0.60, h * 0.19, w * 0.69, h * 0.19)
          ..lineTo(w * 0.80, h * 0.19)
          ..lineTo(w * 0.80, h * 0.04)
          ..lineTo(w * 0.64, h * 0.04)
          ..quadraticBezierTo(w * 0.42, h * 0.04, w * 0.42, h * 0.25)
          ..lineTo(w * 0.42, h * 0.37)
          ..lineTo(w * 0.26, h * 0.37)
          ..lineTo(w * 0.26, h * 0.54)
          ..lineTo(w * 0.42, h * 0.54)
          ..lineTo(w * 0.42, h * 0.96)
          ..close();
        canvas.drawPath(path, fill);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _SocialGlyphPainter oldDelegate) =>
      oldDelegate.channel != channel;
}
