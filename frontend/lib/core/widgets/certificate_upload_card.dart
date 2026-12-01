import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_theme.dart';
import '../utils/record_file_helper.dart';

/// Reusable Certificate Upload Card for:
/// - Doctor Registration (Medical / Dental Council Registration Certificate)
/// - Clinic Registration (DM&HO Registration Certificate)
/// - Rejected / Missing Certificate Re-upload in Doctor & Clinic Dashboards
/// Supports PDF, JPG, JPEG, and PNG with inline preview, Replace, and Remove options.
class CertificateUploadCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final PickedRecordFile? selectedFile;
  final String? errorText;
  final bool enabled;
  final bool isRequired;
  final String keyPrefix;
  final VoidCallback onPickFile;
  final VoidCallback? onRemoveFile;

  const CertificateUploadCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selectedFile,
    required this.onPickFile,
    this.onRemoveFile,
    this.errorText,
    this.enabled = true,
    this.isRequired = true,
    this.keyPrefix = 'cert',
  });

  @override
  Widget build(BuildContext context) {
    final hasFile = selectedFile != null && selectedFile!.bytes.isNotEmpty;
    final hasError = errorText != null && errorText!.trim().isNotEmpty;

    return Column(
      key: Key('${keyPrefix}_upload_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: hasError
                  ? AppTheme.gsRed
                  : (hasFile ? AppTheme.gsNavy.withValues(alpha: 0.45) : const Color(0xFFE2E8F0)),
              width: hasError ? 1.5 : 1.1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildPreviewBox(hasFile),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: const Color(0xFF0F172A),
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isRequired) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppTheme.gsRed.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'Required',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.gsRed,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          hasFile
                              ? '${selectedFile!.name} · ${selectedFile!.formattedSize} (${selectedFile!.extension.toUpperCase()})'
                              : subtitle,
                          key: Key('${keyPrefix}_file_summary'),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: hasFile ? AppTheme.gsNavy : const Color(0xFF64748B),
                            fontWeight: hasFile ? FontWeight.w600 : FontWeight.w400,
                            height: 1.35,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Accepted: PDF, JPG, JPEG, PNG · Max 10 MB · Private & Admin-only review',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            color: const Color(0xFF64748B),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    key: Key('${keyPrefix}_pick_button'),
                    onPressed: enabled ? onPickFile : null,
                    icon: Icon(
                      hasFile ? Icons.swap_horiz_rounded : Icons.upload_file_rounded,
                      size: 16,
                    ),
                    label: Text(
                      hasFile ? 'Replace Document' : 'Upload Certificate',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.gsNavy,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  if (hasFile && onRemoveFile != null)
                    TextButton.icon(
                      key: Key('${keyPrefix}_remove_button'),
                      onPressed: enabled ? onRemoveFile : null,
                      icon: const Icon(Icons.delete_outline_rounded, size: 16),
                      label: const Text(
                        'Remove',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.gsRed,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (hasError) ...[
          const SizedBox(height: 6),
          Text(
            errorText!,
            key: Key('${keyPrefix}_error_text'),
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.gsRed,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPreviewBox(bool hasFile) {
    return Container(
      key: Key('${keyPrefix}_preview'),
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        color: hasFile
            ? AppTheme.gsNavy.withValues(alpha: 0.08)
            : const Color(0xFFE2E8F0).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasFile
              ? AppTheme.gsNavy.withValues(alpha: 0.25)
              : const Color(0xFFCBD5E1),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: !hasFile
          ? const Icon(Icons.description_outlined, size: 28, color: AppTheme.gsNavy)
          : (selectedFile!.isImage
              ? Image.memory(
                  selectedFile!.bytes,
                  width: 60,
                  height: 60,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(
                    Icons.image_outlined,
                    size: 28,
                    color: AppTheme.gsNavy,
                  ),
                )
              : const Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.picture_as_pdf_rounded, size: 26, color: AppTheme.gsRed),
                    SizedBox(height: 2),
                    Text(
                      'PDF',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.gsRed,
                      ),
                    ),
                  ],
                )),
    );
  }
}
