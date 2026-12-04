import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/referral_model.dart';
import '../services/patient_problem_service.dart';
import '../theme/app_theme.dart';

/// Responsive Review & Dispatch dialog for sending the accepted-referral
/// WhatsApp appointment confirmation directly to the REFERRED patient's
/// registered mobile number via the secure backend WhatsApp Business API,
/// with a clearly distinguished manual `wa.me` fallback when the API is unavailable.
class AcceptedReferralWhatsAppDialog extends StatefulWidget {
  final PatientReferral referral;
  final Future<Map<String, dynamic>> Function({
    required String referralId,
    required String message,
    required bool whatsappConsent,
    String? deliveryMode,
  })? onSendOverride;
  final Future<Map<String, dynamic>> Function()? onConfigStatusOverride;
  final Future<bool> Function(Uri uri)? onLaunchWhatsAppOverride;

  const AcceptedReferralWhatsAppDialog({
    super.key,
    required this.referral,
    this.onSendOverride,
    this.onConfigStatusOverride,
    this.onLaunchWhatsAppOverride,
  });

  static Future<Map<String, dynamic>?> show(
    BuildContext context, {
    required PatientReferral referral,
    Future<Map<String, dynamic>> Function({
      required String referralId,
      required String message,
      required bool whatsappConsent,
      String? deliveryMode,
    })? onSendOverride,
    Future<Map<String, dynamic>> Function()? onConfigStatusOverride,
    Future<bool> Function(Uri uri)? onLaunchWhatsAppOverride,
  }) {
    if (!referral.isAcceptedLifecycle) {
      return Future.value(null);
    }
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => AcceptedReferralWhatsAppDialog(
        referral: referral,
        onSendOverride: onSendOverride,
        onConfigStatusOverride: onConfigStatusOverride,
        onLaunchWhatsAppOverride: onLaunchWhatsAppOverride,
      ),
    );
  }

  @override
  State<AcceptedReferralWhatsAppDialog> createState() =>
      _AcceptedReferralWhatsAppDialogState();
}

class _AcceptedReferralWhatsAppDialogState
    extends State<AcceptedReferralWhatsAppDialog> {
  late final String _prefilledMessage;
  bool _showPreview = true;
  bool _patientConsentGranted = true;
  bool _isCheckingConfig = false;
  bool? _apiReadyForDirectSend;
  bool _testingModeBlocked = false;
  bool _isSending = false;
  bool _hasSentSuccessfully = false;
  bool _hasOpenedManualWhatsApp = false;
  bool _showFallbackActions = false;
  String? _statusMessage;
  String? _providerStatus;
  String? _serverFallbackWaMeUrl;
  bool _isError = false;
  bool _isManualStatus = false;

  String _resolvePublicClinicContact() {
    final ref = widget.referral;
    if (ref.effectiveDestinationClinicPhone.isNotEmpty) {
      return ref.effectiveDestinationClinicPhone;
    }
    final svc = PatientProblemService();
    final destClinicId = ref.clinicId.trim();
    if (destClinicId.isNotEmpty && destClinicId != ref.referringClinicId.trim()) {
      for (final c in svc.allClinics) {
        if (c.id.trim() == destClinicId || c.userId.trim() == destClinicId) {
          if (c.phone.trim().isNotEmpty) return c.phone.trim();
        }
      }
    }
    final destDocId = ref.doctorId.trim();
    if (destDocId.isNotEmpty) {
      for (final d in svc.allDoctors) {
        if ((d.id == destDocId || d.userId == destDocId) && d.hasClinicContact) {
          return d.formattedClinicContact;
        }
      }
    }
    final destClinicName = ref.effectiveDestinationClinicName.trim().toLowerCase();
    if (destClinicName.isNotEmpty) {
      for (final c in svc.allClinics) {
        if (c.clinicName.trim().toLowerCase() == destClinicName && c.phone.trim().isNotEmpty) {
          return c.phone.trim();
        }
      }
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    final resolvedClinicContact = _resolvePublicClinicContact();
    _prefilledMessage = widget.referral.buildAcceptedWhatsAppMessage(
      clinicContactOverride: resolvedClinicContact.isNotEmpty ? resolvedClinicContact : null,
    );
    _apiReadyForDirectSend = widget.referral.whatsappProviderConfigured;
    final existingStatus = widget.referral.whatsappStatus.trim().toLowerCase();
    if (existingStatus == 'delivered') {
      _providerStatus = 'Delivered';
      _hasSentSuccessfully = true;
      _statusMessage = 'WhatsApp message confirmed Delivered by provider.';
    } else if (existingStatus == 'sent') {
      _providerStatus = 'Sent';
      _hasSentSuccessfully = true;
      _statusMessage =
          'WhatsApp message submitted successfully. Awaiting delivery confirmation.';
    } else if (existingStatus == 'manualshareopened') {
      _providerStatus = 'ManualShareOpened';
      _hasOpenedManualWhatsApp = true;
      _isManualStatus = true;
      _showFallbackActions = true;
      _statusMessage =
          'Opened in WhatsApp (Manual Share — not verified as API delivery).';
    }
    if (widget.referral.whatsappManualFallbackUrl.isNotEmpty) {
      _serverFallbackWaMeUrl = widget.referral.whatsappManualFallbackUrl;
    }
    _loadWhatsAppConfigStatus();
  }

  Future<void> _loadWhatsAppConfigStatus() async {
    if (widget.onConfigStatusOverride == null &&
        widget.onSendOverride != null &&
        widget.referral.whatsappProviderConfigured != null) {
      // Deterministic test setup already specifies config state
      if (widget.referral.whatsappProviderConfigured == false) {
        _showFallbackActions = true;
      }
      return;
    }
    setState(() => _isCheckingConfig = true);
    try {
      final res = widget.onConfigStatusOverride != null
          ? await widget.onConfigStatusOverride!()
          : await PatientProblemService().getWhatsAppConfigStatus();
      if (!mounted) return;
      final ready = res['readyForDirectSend'] == true;
      final testingBlocked = res['testingModeBlocked'] == true;
      setState(() {
        _isCheckingConfig = false;
        _apiReadyForDirectSend = ready;
        _testingModeBlocked = testingBlocked;
        if (!ready) {
          _showFallbackActions = true;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isCheckingConfig = false);
    }
  }

  Future<void> _handleCopyMessage() async {
    await Clipboard.setData(ClipboardData(text: _prefilledMessage));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('WhatsApp message copied to clipboard.'),
        backgroundColor: AppTheme.gsNavy,
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleOpenManualWhatsApp() async {
    final uri = (_serverFallbackWaMeUrl != null &&
            _serverFallbackWaMeUrl!.trim().isNotEmpty)
        ? Uri.tryParse(_serverFallbackWaMeUrl!.trim())
        : widget.referral.buildManualWhatsAppUri(customMessage: _prefilledMessage);

    if (uri == null) {
      setState(() {
        _isError = true;
        _isManualStatus = false;
        _providerStatus = 'InvalidPhone';
        _statusMessage =
            'Referred patient registered mobile number is missing or invalid. Cannot open WhatsApp chat.';
      });
      return;
    }

    bool launched = false;
    try {
      if (widget.onLaunchWhatsAppOverride != null) {
        launched = await widget.onLaunchWhatsAppOverride!(uri);
      } else {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {
      launched = false;
    }

    if (!mounted) return;

    if (!launched) {
      setState(() {
        _isError = true;
        _isManualStatus = false;
        _providerStatus = 'ManualLaunchFailed';
        _statusMessage =
            'Could not open WhatsApp on this device. You can copy the message below and paste it in WhatsApp.';
      });
      return;
    }

    // Record manual share distinctly on backend (NEVER marks as API Sent or Delivered)
    try {
      if (widget.onSendOverride != null) {
        await widget.onSendOverride!(
          referralId: widget.referral.id,
          message: _prefilledMessage,
          whatsappConsent: _patientConsentGranted,
          deliveryMode: 'manual_fallback',
        );
      } else {
        await PatientProblemService().sendAcceptedReferralWhatsApp(
          widget.referral.id,
          customMessage: _prefilledMessage,
          whatsappConsent: _patientConsentGranted,
          deliveryMode: 'manual_fallback',
        );
      }
    } catch (_) {
      // Non-fatal: manual launch already succeeded
    }

    if (!mounted) return;
    setState(() {
      _hasOpenedManualWhatsApp = true;
      _isError = false;
      _isManualStatus = true;
      _providerStatus = 'ManualShareOpened';
      _statusMessage =
          'Opened patient WhatsApp chat with pre-filled message. Please press Send in WhatsApp. (Manual share — not tracked as WhatsApp Business API delivery.)';
    });
  }

  Future<void> _handleSendWhatsApp() async {
    // Prevent duplicate dispatches from repeated clicks
    if (_isSending || _hasSentSuccessfully) return;

    if (!_patientConsentGranted) {
      setState(() {
        _isError = true;
        _isManualStatus = false;
        _providerStatus = 'ConsentNotGranted';
        _statusMessage =
            'Please confirm patient notification consent before sending via WhatsApp.';
      });
      return;
    }

    final validDigits = widget.referral.formattedReferredWhatsAppDigits;
    if (validDigits.isEmpty) {
      setState(() {
        _isError = true;
        _isManualStatus = false;
        _showFallbackActions = true;
        _providerStatus = 'InvalidPhone';
        _statusMessage =
            'Referred patient registered mobile number is missing or invalid. Please verify the 10-digit mobile / country code.';
      });
      return;
    }

    setState(() {
      _isSending = true;
      _isError = false;
      _isManualStatus = false;
      _statusMessage = null;
    });

    try {
      final res = widget.onSendOverride != null
          ? await widget.onSendOverride!(
              referralId: widget.referral.id,
              message: _prefilledMessage,
              whatsappConsent: _patientConsentGranted,
              deliveryMode: 'api',
            )
          : await PatientProblemService().sendAcceptedReferralWhatsApp(
              widget.referral.id,
              customMessage: _prefilledMessage,
              whatsappConsent: _patientConsentGranted,
            );

      if (!mounted) return;

      final waObj = res['whatsappNotification'] is Map
          ? Map<String, dynamic>.from(res['whatsappNotification'] as Map)
          : const <String, dynamic>{};
      final rawStatus = (waObj['whatsappStatus'] ??
              res['whatsappStatus'] ??
              (res['success'] == true ? 'Sent' : 'Failed'))
          .toString()
          .trim();
      final waMeUrl = (res['waMeUrl'] ?? waObj['waMeUrl'] ?? '').toString().trim();
      if (waMeUrl.isNotEmpty) {
        _serverFallbackWaMeUrl = waMeUrl;
      }

      final isDedup = res['deduplicated'] == true ||
          res['alreadySent'] == true ||
          waObj['deduplicated'] == true;
      final statusLower = rawStatus.toLowerCase();
      final isOk = res['success'] == true ||
          statusLower == 'sent' ||
          statusLower == 'delivered';

      String friendlyStatus;
      bool enableFallback = false;

      if (isDedup) {
        friendlyStatus =
            'WhatsApp confirmation was already submitted (duplicate send prevented).';
      } else if (statusLower == 'delivered') {
        friendlyStatus = 'Delivered — WhatsApp delivery confirmed by provider.';
      } else if (statusLower == 'sent') {
        friendlyStatus =
            'WhatsApp message submitted successfully. Awaiting delivery confirmation.';
      } else if (statusLower == 'notconfigured') {
        enableFallback = true;
        _apiReadyForDirectSend = false;
        friendlyStatus =
            'Direct WhatsApp Business API is currently unavailable on the server (provider credentials pending). Use Open in WhatsApp below to send manually.';
      } else if (statusLower == 'blockedintestingmode') {
        enableFallback = true;
        _apiReadyForDirectSend = false;
        _testingModeBlocked = true;
        friendlyStatus =
            'Direct WhatsApp Business API sending is paused in staging testing mode. Use Open in WhatsApp below to share manually.';
      } else if (statusLower == 'blockedbytestallowlist') {
        enableFallback = true;
        friendlyStatus = (waObj['failureReason'] ??
                waObj['error'] ??
                'This number is not in the authorized staging WhatsApp test allowlist. Use Open in WhatsApp below to share manually.')
            .toString();
      } else {
        enableFallback = true;
        friendlyStatus = (waObj['failureReason'] ??
                waObj['error'] ??
                res['message'] ??
                'Could not deliver via WhatsApp Business API. You can use Open in WhatsApp below to send manually.')
            .toString();
      }

      setState(() {
        _isSending = false;
        _hasSentSuccessfully = isOk;
        _providerStatus = rawStatus;
        _isError = !isOk;
        _isManualStatus = false;
        _showFallbackActions = !isOk && enableFallback;
        _statusMessage = friendlyStatus;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _isError = true;
        _isManualStatus = false;
        _showFallbackActions = true;
        _providerStatus = 'Failed';
        _statusMessage =
            'Network error while sending via WhatsApp API. You can use Open in WhatsApp below to share manually.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ref = widget.referral;
    final mq = MediaQuery.of(context);
    final maxH = (mq.size.height - mq.viewInsets.bottom).clamp(360.0, 760.0);
    final recipientPhone = ref.referredPatientMobile.trim().isNotEmpty
        ? ref.referredPatientMobile.trim()
        : 'Not Available';
    final formattedE164 = ref.formattedReferredWhatsAppDigits.isNotEmpty
        ? '+${ref.formattedReferredWhatsAppDigits}'
        : recipientPhone;
    final doctorLabel = ref.effectiveAcceptedByDoctorName.isNotEmpty
        ? ref.effectiveAcceptedByDoctorName
        : ref.doctorName;
    final clinicLabel = ref.effectiveDestinationClinicName.isNotEmpty
        ? ref.effectiveDestinationClinicName
        : 'GS Health Partner Clinic';
    final clinicContact = _resolvePublicClinicContact();
    final clinicAddr = ref.effectiveDestinationClinicAddress.isNotEmpty
        ? ref.effectiveDestinationClinicAddress
        : 'Address available in GS Health App';

    final bool apiUnavailable = _apiReadyForDirectSend == false;
    final bool showFallbackPanel =
        !_hasSentSuccessfully && (apiUnavailable || _showFallbackActions);

    return Dialog(
      key: Key('accepted_referral_whatsapp_dialog_${ref.id}'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: Colors.white,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 520, maxHeight: maxH * 0.90),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.chat_rounded,
                          color: Color(0xFF047857), size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Send WhatsApp Message',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            'Accepted Referral • ${ref.displayReferralId}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textMuted,
                              fontWeight: FontWeight.w600,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('wa_dialog_close_btn'),
                      onPressed: () => Navigator.of(context).pop({
                        'sent': _hasSentSuccessfully,
                        'manualShareOpened': _hasOpenedManualWhatsApp,
                        'whatsappStatus': _providerStatus,
                      }),
                      icon: const Icon(Icons.close_rounded,
                          color: AppTheme.textMuted, size: 20),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),

              // Scrollable Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Recipient Summary Card (strictly REFERRED patient mobile)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _detailRow(
                                'Referred Patient', ref.referredPatientName),
                            _detailRow(
                              'Patient Mobile',
                              recipientPhone,
                              valueKey:
                                  Key('wa_referred_patient_mobile_${ref.id}'),
                              highlight: true,
                            ),
                            if (formattedE164 != recipientPhone &&
                                ref.formattedReferredWhatsAppDigits.isNotEmpty)
                              _detailRow('WhatsApp E.164', formattedE164),
                            _detailRow('Accepted By', doctorLabel),
                            _detailRow('Clinic', clinicLabel),
                            _detailRow(
                              'Clinic Contact',
                              clinicContact.isNotEmpty ? clinicContact : 'Not Available',
                              valueKey: Key('wa_clinic_contact_${ref.id}'),
                              highlight: clinicContact.isNotEmpty,
                            ),
                            _detailRow('Address', clinicAddr),
                            _detailRow(
                              'Confirmed Slot',
                              '${ref.effectiveAppointmentDate.isNotEmpty ? ref.effectiveAppointmentDate : 'Scheduled'} • '
                                  '${ref.effectiveAppointmentTime.isNotEmpty ? ref.effectiveAppointmentTime : 'Scheduled'} '
                                  '(${ref.effectiveConsultationMode})',
                            ),
                            _detailRow(
                              'Appointment Ref',
                              ref.effectiveAppointmentReference,
                            ),
                            if (ref.appointmentStatus.isNotEmpty)
                              _detailRow(
                                  'Appointment Status', ref.appointmentStatus),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Preview Message Toggle (Copy Message is NOT shown as a primary action when direct API sending is available)
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            key: Key('wa_preview_toggle_btn_${ref.id}'),
                            onPressed: () =>
                                setState(() => _showPreview = !_showPreview),
                            icon: Icon(
                              _showPreview
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              size: 16,
                            ),
                            label: Text(
                              _showPreview ? 'Hide Preview' : 'Preview Message',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.gsNavy,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                            ),
                          ),
                          if (_isCheckingConfig)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else if (_apiReadyForDirectSend == true)
                            Container(
                              key: Key('wa_api_ready_chip_${ref.id}'),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                color: const Color(0xFFECFDF5),
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: const Color(0xFFA7F3D0)),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_rounded,
                                      size: 13, color: Color(0xFF047857)),
                                  SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'WhatsApp Business API Ready',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF047857),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),

                      if (_showPreview) ...[
                        const SizedBox(height: 10),
                        Container(
                          key: Key('wa_message_preview_box_${ref.id}'),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF0FDF4),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFBBF7D0)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Row(
                                children: [
                                  Icon(Icons.article_outlined,
                                      size: 14, color: Color(0xFF047857)),
                                  SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'WhatsApp Message Preview',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF047857),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: const Color(0xFFD1FAE5)),
                                ),
                                child: Center(
                                  child: Image.asset(
                                    'assets/gs_health_full_logo.png',
                                    key: Key('wa_preview_gs_logo_${ref.id}'),
                                    height: 44,
                                    fit: BoxFit.contain,
                                    errorBuilder: (_, __, ___) => const Text(
                                      'GS HEALTH',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.gsNavy,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              SelectableText(
                                _prefilledMessage,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF0F172A),
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),

                      // Consent verification checkbox
                      CheckboxListTile(
                        key: Key('wa_consent_checkbox_${ref.id}'),
                        value: _patientConsentGranted,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          'Patient notification consent confirmed (dispatches securely via backend WhatsApp Business API)',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textDark),
                        ),
                        onChanged: _hasSentSuccessfully
                            ? null
                            : (v) => setState(
                                () => _patientConsentGranted = v ?? false),
                      ),

                      // Truthful Delivery Status Feedback Banner
                      if (_statusMessage != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          key: Key('wa_dispatch_status_banner_${ref.id}'),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: _isError
                                ? const Color(0xFFFEF2F2)
                                : (_isManualStatus
                                    ? const Color(0xFFFFFBEB)
                                    : const Color(0xFFECFDF5)),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _isError
                                  ? AppTheme.gsRed.withValues(alpha: 0.4)
                                  : (_isManualStatus
                                      ? const Color(0xFFF59E0B)
                                          .withValues(alpha: 0.5)
                                      : const Color(0xFF047857)
                                          .withValues(alpha: 0.35)),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_providerStatus != null &&
                                  _providerStatus!.isNotEmpty)
                                Text(
                                  _isManualStatus
                                      ? 'Manual Share (Not API Delivery)'
                                      : 'Status: $_providerStatus',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: _isError
                                        ? AppTheme.gsRed
                                        : (_isManualStatus
                                            ? const Color(0xFFB45309)
                                            : const Color(0xFF047857)),
                                  ),
                                ),
                              const SizedBox(height: 3),
                              Text(
                                _statusMessage!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: _isError
                                      ? AppTheme.gsRed
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Fallback Behaviour Panel — shown ONLY when WhatsApp Business API is unavailable or fails
                      if (showFallbackPanel) ...[
                        const SizedBox(height: 10),
                        Container(
                          key: Key('wa_manual_fallback_card_${ref.id}'),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFBEB),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                                color: const Color(0xFFFDE68A)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.open_in_new_rounded,
                                      size: 16, color: Color(0xFFB45309)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _testingModeBlocked
                                          ? 'Manual WhatsApp Share (API Paused in Staging Testing)'
                                          : 'Manual WhatsApp Fallback (API Unavailable)',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF92400E),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Opens the patient\'s WhatsApp chat with the pre-filled confirmation so you can press Send manually. Manual sharing is tracked separately from WhatsApp Business API delivery.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFF78350F),
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  ElevatedButton.icon(
                                    key: Key('wa_open_manual_chat_btn_${ref.id}'),
                                    onPressed: _handleOpenManualWhatsApp,
                                    icon: const Icon(Icons.chat_bubble_outline_rounded,
                                        size: 15),
                                    label: const Text(
                                      'Open in WhatsApp',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700),
                                    ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: const Color(0xFF128C7E),
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 8),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8)),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    key: Key('wa_copy_message_btn_${ref.id}'),
                                    onPressed: _handleCopyMessage,
                                    icon: const Icon(Icons.copy_rounded,
                                        size: 15),
                                    label: const Text(
                                      'Copy Message',
                                      style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppTheme.gsNavy,
                                      backgroundColor: Colors.white,
                                      side: const BorderSide(
                                          color: Color(0xFFCBD5E1)),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 8),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Sticky Non-Overlapping Footer
              Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                  borderRadius:
                      BorderRadius.vertical(bottom: Radius.circular(20)),
                ),
                child: Row(
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(context).pop({
                        'sent': _hasSentSuccessfully,
                        'manualShareOpened': _hasOpenedManualWhatsApp,
                        'whatsappStatus': _providerStatus,
                      }),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text('Close'),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        key: Key('wa_send_now_btn_${ref.id}'),
                        onPressed: (_isSending || _hasSentSuccessfully)
                            ? null
                            : _handleSendWhatsApp,
                        icon: _isSending
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : Icon(
                                _hasSentSuccessfully
                                    ? Icons.check_rounded
                                    : Icons.send_rounded,
                                size: 16,
                              ),
                        label: Text(
                          _isSending
                              ? 'Sending...'
                              : (_hasSentSuccessfully
                                  ? (_providerStatus?.toLowerCase() ==
                                          'delivered'
                                      ? 'Delivered'
                                      : 'WhatsApp Submitted')
                                  : 'Send WhatsApp'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF047857),
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: const Color(0xFF94A3B8),
                          disabledForegroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                              vertical: 11, horizontal: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(
    String label,
    String value, {
    Key? valueKey,
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Text(
              '$label:',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              key: valueKey,
              style: TextStyle(
                fontSize: 12,
                fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
                color: highlight ? AppTheme.gsNavy : AppTheme.textDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
