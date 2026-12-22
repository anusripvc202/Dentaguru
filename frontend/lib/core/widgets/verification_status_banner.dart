import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../utils/record_file_helper.dart';
import 'certificate_upload_card.dart';
import 'responsive_modal_sheet.dart';

/// Displays certificate verification status (Pending Verification, Rejected with Reason,
/// Resubmitted, or Legacy Missing Certificate) for logged-in Doctors and Clinics,
/// with an inline Re-upload / Upload Corrected Certificate workflow.
class VerificationStatusBanner extends StatefulWidget {
  final String entityType; // 'doctor' | 'clinic'
  final String entityId;
  final String? initialStatus;
  final String? initialRejectionReason;
  final String? initialCertificateFileName;
  final bool? initialHasCertificate;
  final String? specialty;
  final VoidCallback? onStatusUpdated;

  const VerificationStatusBanner({
    super.key,
    required this.entityType,
    required this.entityId,
    this.initialStatus,
    this.initialRejectionReason,
    this.initialCertificateFileName,
    this.initialHasCertificate,
    this.specialty,
    this.onStatusUpdated,
  });

  @override
  State<VerificationStatusBanner> createState() => _VerificationStatusBannerState();
}

class _VerificationStatusBannerState extends State<VerificationStatusBanner> {
  String _status = 'PENDING_VERIFICATION';
  String _rejectionReason = '';
  String _certificateFileName = '';
  bool _hasCertificate = false;
  bool _isLoading = false;
  bool _loadedOnce = false;

  @override
  void initState() {
    super.initState();
    _status = _normalizeStatus(widget.initialStatus);
    _rejectionReason = (widget.initialRejectionReason ?? '').trim();
    _certificateFileName = (widget.initialCertificateFileName ?? '').trim();
    _hasCertificate = widget.initialHasCertificate ?? _certificateFileName.isNotEmpty;
    _fetchLiveStatus();
  }

  String _normalizeStatus(String? raw) {
    final s = (raw ?? '').trim().toUpperCase();
    if (s == 'APPROVED' || s == 'VERIFIED') return 'APPROVED';
    if (s == 'REJECTED') return 'REJECTED';
    if (s == 'RESUBMITTED') return 'RESUBMITTED';
    return 'PENDING_VERIFICATION';
  }

  Future<void> _fetchLiveStatus() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    try {
      final res = await ApiService().getMyVerificationStatus();
      if (!mounted) return;
      if (res['success'] == true && res['verification'] is Map) {
        final v = Map<String, dynamic>.from(res['verification'] as Map);
        setState(() {
          _status = _normalizeStatus(v['verificationStatus']?.toString());
          _rejectionReason = (v['rejectionReason'] ?? '').toString().trim();
          _certificateFileName = (v['certificateFileName'] ?? '').toString().trim();
          _hasCertificate = v['hasCertificate'] == true || _certificateFileName.isNotEmpty;
          _loadedOnce = true;
          _isLoading = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _loadedOnce = true;
        _isLoading = false;
      });
    }
  }

  bool get _isClinic => widget.entityType == 'clinic';

  String get _certificateLabel {
    if (_isClinic) return 'DM&HO Registration Certificate';
    final lower = (widget.specialty ?? '').toLowerCase();
    if (lower.contains('dent') || lower.contains('orthodont') || lower.contains('oral')) {
      return 'Dental Council Registration Certificate';
    }
    return 'Medical / Dental Council Registration Certificate';
  }

  Future<void> _openReuploadSheet() async {
    PickedRecordFile? pickedFile;
    String? errorMsg;
    bool isUploading = false;

    final uploaded = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return ResponsiveBottomSheetContainer(
              maxHeightFactor: 0.90,
              contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              extraBottomPadding: 20,
              header: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: const Color(0xFFCBD5E1),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: AppTheme.gsNavy.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(Icons.upload_file_rounded, color: AppTheme.gsNavy, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _status == 'REJECTED'
                                  ? 'Upload Corrected Certificate'
                                  : 'Upload Registration Certificate',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _certificateLabel,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: AppTheme.textMuted,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: Key('reupload_${widget.entityType}_close_btn'),
                        onPressed: isUploading ? null : () => Navigator.of(sheetCtx).pop(),
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF475569)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ),
              footer: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: Key('reupload_${widget.entityType}_submit_btn'),
                    onPressed: isUploading
                        ? null
                        : () async {
                            if (pickedFile == null || pickedFile!.bytes.isEmpty) {
                              setSheetState(() {
                                errorMsg = 'Please select a certificate file before submitting.';
                              });
                              return;
                            }
                            setSheetState(() {
                              isUploading = true;
                              errorMsg = null;
                            });
                            final res = await ApiService().uploadVerificationCertificate(
                              entityType: widget.entityType,
                              entityId: widget.entityId,
                              bytes: pickedFile!.bytes,
                              fileName: pickedFile!.name,
                              mimeType: pickedFile!.mimeType,
                            );
                            if (!sheetCtx.mounted) return;
                            if (res['success'] == true) {
                              Navigator.of(sheetCtx).pop(res);
                            } else {
                              setSheetState(() {
                                isUploading = false;
                                errorMsg = (res['message'] ?? 'Failed to upload certificate.').toString();
                              });
                            }
                          },
                    icon: isUploading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.cloud_upload_rounded, size: 18),
                    label: Text(
                      isUploading ? 'Uploading...' : 'Submit for Admin Approval',
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(double.infinity, 48),
                      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_status == 'REJECTED' && _rejectionReason.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Previous Rejection Reason',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.gsRed,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _rejectionReason,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12.5,
                              color: const Color(0xFF7F1D1D),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  CertificateUploadCard(
                    keyPrefix: 'reupload_${widget.entityType}_cert',
                    title: _certificateLabel,
                    subtitle: 'Upload a clear, valid PDF, JPG, JPEG, or PNG document for Admin verification.',
                    selectedFile: pickedFile,
                    errorText: errorMsg,
                    enabled: !isUploading,
                    isRequired: true,
                    onPickFile: () async {
                      final file = await RecordFileHelper.pickRecordFile();
                      if (file == null) return;
                      final ext = file.extension.trim().toUpperCase();
                      if (!const ['PDF', 'JPG', 'JPEG', 'PNG'].contains(ext)) {
                        setSheetState(() {
                          errorMsg = 'Unsupported file format. Allowed: PDF, JPG, JPEG, PNG.';
                        });
                        return;
                      }
                      if (file.sizeBytes > 10 * 1024 * 1024) {
                        setSheetState(() {
                          errorMsg = 'Certificate exceeds the 10 MB limit.';
                        });
                        return;
                      }
                      setSheetState(() {
                        pickedFile = file;
                        errorMsg = null;
                      });
                    },
                    onRemoveFile: () {
                      setSheetState(() {
                        pickedFile = null;
                        errorMsg = null;
                      });
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (uploaded != null && mounted) {
      final v = uploaded['verification'] is Map
          ? Map<String, dynamic>.from(uploaded['verification'] as Map)
          : <String, dynamic>{};
      setState(() {
        _status = _normalizeStatus(v['verificationStatus']?.toString() ?? 'RESUBMITTED');
        _rejectionReason = '';
        _certificateFileName = (v['certificateFileName'] ?? _certificateFileName).toString();
        _hasCertificate = true;
      });
      widget.onStatusUpdated?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            (uploaded['message'] ?? 'Certificate submitted for Admin verification.').toString(),
          ),
          backgroundColor: AppTheme.gsNavy,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Approved profiles do not need a warning banner
    if (_status == 'APPROVED') return const SizedBox.shrink();
    // Avoid flashing banner when no initial status was provided and live fetch hasn't confirmed non-approved status
    if (!_loadedOnce && widget.initialStatus == null) return const SizedBox.shrink();

    final isRejected = _status == 'REJECTED';
    final isResubmitted = _status == 'RESUBMITTED';
    final bgColor = isRejected
        ? const Color(0xFFFEF2F2)
        : (isResubmitted ? const Color(0xFFEFF6FF) : const Color(0xFFFFFBEB));
    final borderColor = isRejected
        ? const Color(0xFFFCA5A5)
        : (isResubmitted ? const Color(0xFF93C5FD) : const Color(0xFFFCD34D));
    final accentColor = isRejected
        ? AppTheme.gsRed
        : (isResubmitted ? AppTheme.gsNavy : const Color(0xFFB45309));

    final String titleText = isRejected
        ? 'Certificate Rejected — Re-upload Required'
        : (isResubmitted
            ? 'Certificate Resubmitted — Awaiting Admin Approval'
            : (!_hasCertificate
                ? 'Verification Certificate Required'
                : 'Pending Admin Verification'));

    final String bodyText = isRejected
        ? 'Your ${_isClinic ? "clinic" : "doctor"} profile is hidden from public listings until a corrected $_certificateLabel is approved by Admin.'
        : (isResubmitted
            ? 'Your corrected certificate (${_certificateFileName.isNotEmpty ? _certificateFileName : "uploaded"}) has been received and is pending fresh Admin approval.'
            : (!_hasCertificate
                ? 'Please upload your $_certificateLabel so Admin can review and approve your profile for public visibility.'
                : 'Your $_certificateLabel is under Admin review. Your ${_isClinic ? "clinic" : "doctor"} profile will become publicly visible once approved.'));

    return Container(
      key: Key('verification_status_banner_${widget.entityType}'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isRejected
                    ? Icons.error_outline_rounded
                    : (isResubmitted ? Icons.hourglass_top_rounded : Icons.verified_user_outlined),
                color: accentColor,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titleText,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: accentColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      bodyText,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.2,
                        color: const Color(0xFF334155),
                        height: 1.4,
                      ),
                    ),
                    if (isRejected && _rejectionReason.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Text(
                          'Rejection Reason: $_rejectionReason',
                          key: Key('verification_rejection_reason_${widget.entityType}'),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.2,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF991B1B),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ElevatedButton.icon(
                key: Key('verification_reupload_button_${widget.entityType}'),
                onPressed: _openReuploadSheet,
                icon: const Icon(Icons.upload_file_rounded, size: 16),
                label: Text(
                  isRejected
                      ? 'Upload Corrected Certificate'
                      : (_hasCertificate ? 'Replace Certificate' : 'Upload Certificate'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isRejected ? AppTheme.gsRed : AppTheme.gsNavy,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
