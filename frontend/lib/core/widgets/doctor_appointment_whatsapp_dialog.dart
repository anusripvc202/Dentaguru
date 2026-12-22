import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/patient_problem_service.dart';
import '../theme/app_theme.dart';
import '../utils/appointment_whatsapp_helper.dart';
import '../utils/clinic_directions_helper.dart';
import '../utils/record_file_helper.dart';

/// Branded GS Health WhatsApp preview & direct-send dialog for Doctor Dashboard appointments.
///
/// Displays the official GS Health logo above the message preview, launches WhatsApp directly
/// to the patient's mobile number (`https://wa.me/<digits>?text=...`), and offers a one-click
/// **Download GS Health Logo** action for attaching the logo image in WhatsApp Web/App.
class DoctorAppointmentWhatsAppDialog extends StatefulWidget {
  final String appointmentId;
  final String patientName;
  final String patientPhone;
  final String doctorName;
  final String clinicName;
  final String clinicContactNumber;
  final String clinicLocation;
  final String locationMapUrl;
  final String appointmentDate;
  final String appointmentTime;
  final String consultationMode;
  final String problemCategory;
  final String statusLabel;

  const DoctorAppointmentWhatsAppDialog({
    super.key,
    required this.appointmentId,
    required this.patientName,
    required this.patientPhone,
    required this.doctorName,
    required this.clinicName,
    required this.clinicContactNumber,
    this.clinicLocation = '',
    this.locationMapUrl = '',
    required this.appointmentDate,
    required this.appointmentTime,
    required this.consultationMode,
    required this.problemCategory,
    required this.statusLabel,
  });

  static Future<void> show(
    BuildContext context, {
    required String appointmentId,
    required String patientName,
    required String patientPhone,
    required String doctorName,
    required String clinicName,
    required String clinicContactNumber,
    String clinicLocation = '',
    String locationMapUrl = '',
    required String appointmentDate,
    required String appointmentTime,
    required String consultationMode,
    required String problemCategory,
    required String statusLabel,
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => DoctorAppointmentWhatsAppDialog(
        appointmentId: appointmentId,
        patientName: patientName,
        patientPhone: patientPhone,
        doctorName: doctorName,
        clinicName: clinicName,
        clinicContactNumber: clinicContactNumber,
        clinicLocation: clinicLocation,
        locationMapUrl: locationMapUrl,
        appointmentDate: appointmentDate,
        appointmentTime: appointmentTime,
        consultationMode: consultationMode,
        problemCategory: problemCategory,
        statusLabel: statusLabel,
      ),
    );
  }

  @override
  State<DoctorAppointmentWhatsAppDialog> createState() =>
      _DoctorAppointmentWhatsAppDialogState();
}

class _DoctorAppointmentWhatsAppDialogState
    extends State<DoctorAppointmentWhatsAppDialog> {
  late final String _message;
  late final String _digits;
  bool _isDownloadingLogo = false;
  String? _feedbackBanner;
  bool _isErrorBanner = false;

  ({String location, String mapUrl}) _resolveClinicOrDoctorLocation() {
    String location = widget.clinicLocation.trim();
    String mapUrl = widget.locationMapUrl.trim();
    if (location.isNotEmpty && mapUrl.isNotEmpty) {
      return (location: location, mapUrl: mapUrl);
    }

    final service = PatientProblemService();
    final normClinic = widget.clinicName.trim().toLowerCase();
    final normDoc = widget.doctorName
        .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
        .trim()
        .toLowerCase();

    // 1. Prefer matching ClinicModel (exact clinic address & coordinates)
    ClinicModel? matchedClinic;
    if (normClinic.isNotEmpty && normClinic != 'gs health clinic') {
      for (final c in service.allClinics) {
        final cn = c.clinicName.trim().toLowerCase();
        if (cn.isNotEmpty && cn == normClinic) {
          matchedClinic = c;
          break;
        }
      }
      if (matchedClinic == null) {
        for (final c in service.allClinics) {
          final cn = c.clinicName.trim().toLowerCase();
          if (cn.isNotEmpty && (cn.contains(normClinic) || normClinic.contains(cn))) {
            matchedClinic = c;
            break;
          }
        }
      }
    }

    // 2. Fallback to matching DoctorModel (doctor's saved clinic/location details)
    DoctorModel? matchedDoc;
    if (matchedClinic == null && normDoc.isNotEmpty) {
      for (final d in service.allDoctors) {
        final dn = d.name
            .replaceAll(RegExp(r'^Dr\.?\s*', caseSensitive: false), '')
            .trim()
            .toLowerCase();
        if (dn.isNotEmpty && (dn == normDoc || dn.contains(normDoc) || normDoc.contains(dn))) {
          matchedDoc = d;
          break;
        }
      }
    }

    if (matchedClinic != null) {
      final addr = matchedClinic.clinicAddress.trim().isNotEmpty
          ? matchedClinic.clinicAddress.trim()
          : matchedClinic.location.trim();
      final composed = ClinicDirectionsHelper.composeAddressQuery(
        clinicAddress: addr,
        city: matchedClinic.city,
        state: matchedClinic.state,
        pincode: matchedClinic.pincode,
      );
      if (location.isEmpty && composed.isNotEmpty) {
        location = composed;
      }
      if (mapUrl.isEmpty) {
        final uri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
          latitude: matchedClinic.latitude,
          longitude: matchedClinic.longitude,
          placeId: matchedClinic.placeId,
          clinicName: matchedClinic.clinicName,
          clinicAddress: addr,
          city: matchedClinic.city,
          district: matchedClinic.district,
          state: matchedClinic.state,
          pincode: matchedClinic.pincode,
        );
        if (uri != null) mapUrl = uri.toString();
      }
    } else if (matchedDoc != null) {
      final composed = ClinicDirectionsHelper.composeAddressQuery(
        clinicAddress: matchedDoc.clinicAddress,
        city: matchedDoc.city,
        state: matchedDoc.state,
        pincode: matchedDoc.pincode,
      );
      if (location.isEmpty && composed.isNotEmpty) {
        location = composed;
      }
      if (mapUrl.isEmpty) {
        final uri = ClinicDirectionsHelper.buildGoogleMapsPlaceUri(
          latitude: matchedDoc.latitude,
          longitude: matchedDoc.longitude,
          clinicName: widget.clinicName.trim().isNotEmpty ? widget.clinicName : matchedDoc.clinicName,
          clinicAddress: matchedDoc.clinicAddress,
          city: matchedDoc.city,
          district: matchedDoc.district,
          state: matchedDoc.state,
          pincode: matchedDoc.pincode,
        );
        if (uri != null) mapUrl = uri.toString();
      }
    }

    return (location: location, mapUrl: mapUrl);
  }

  @override
  void initState() {
    super.initState();
    _digits = AppointmentWhatsAppHelper.formatWhatsAppDigits(widget.patientPhone);
    final resolvedLoc = _resolveClinicOrDoctorLocation();
    _message = AppointmentWhatsAppHelper.buildDoctorAppointmentMessage(
      patientName: widget.patientName,
      doctorName: widget.doctorName,
      clinicName: widget.clinicName,
      clinicContactNumber: widget.clinicContactNumber,
      clinicLocation: resolvedLoc.location,
      locationMapUrl: resolvedLoc.mapUrl,
      appointmentDate: widget.appointmentDate,
      appointmentTime: widget.appointmentTime,
      consultationMode: widget.consultationMode,
      problemCategory: widget.problemCategory,
      statusLabel: widget.statusLabel,
    );
  }

  Future<void> _handleOpenWhatsApp() async {
    if (_digits.isEmpty) {
      setState(() {
        _isErrorBanner = true;
        _feedbackBanner = 'Patient mobile number is missing or invalid for WhatsApp.';
      });
      return;
    }

    final launched = await AppointmentWhatsAppHelper.launchDirectWhatsApp(
      patientPhone: widget.patientPhone,
      message: _message,
    );
    if (!mounted) return;
    if (launched) {
      setState(() {
        _isErrorBanner = false;
        _feedbackBanner = 'Opened WhatsApp chat for +$_digits. Press Send in WhatsApp.';
      });
    } else {
      await Clipboard.setData(ClipboardData(text: _message));
      if (!mounted) return;
      setState(() {
        _isErrorBanner = true;
        _feedbackBanner = 'Could not launch WhatsApp automatically. Branded message copied to clipboard.';
      });
    }
  }

  Future<void> _handleDownloadLogo() async {
    if (_isDownloadingLogo) return;
    setState(() => _isDownloadingLogo = true);
    try {
      final byteData = await rootBundle.load('assets/gs_health_full_logo.png');
      final bytes = byteData.buffer.asUint8List();
      final ok = await RecordFileHelper.downloadRecordFile(
        bytes: bytes,
        fileName: 'gs_health_logo.png',
        mimeType: 'image/png',
      );
      if (!mounted) return;
      setState(() {
        _isDownloadingLogo = false;
        _isErrorBanner = !ok;
        _feedbackBanner = ok
            ? 'GS Health logo downloaded (gs_health_logo.png). You can attach it directly in WhatsApp.'
            : 'Logo download is not supported on this device.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isDownloadingLogo = false;
        _isErrorBanner = true;
        _feedbackBanner = 'Unable to download GS Health logo.';
      });
    }
  }

  Future<void> _handleCopyMessage() async {
    await Clipboard.setData(ClipboardData(text: _message));
    if (!mounted) return;
    setState(() {
      _isErrorBanner = false;
      _feedbackBanner = 'Branded GS Health message copied to clipboard.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxH = (mq.size.height - mq.viewInsets.bottom).clamp(360.0, 740.0);
    final recipientLabel = _digits.isNotEmpty
        ? '+$_digits'
        : (widget.patientPhone.trim().isNotEmpty ? widget.patientPhone.trim() : 'Not Available');

    return Dialog(
      key: Key('doctor_appt_whatsapp_dialog_${widget.appointmentId}'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: Colors.white,
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 460, maxHeight: maxH * 0.90),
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
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.chat_rounded, color: Color(0xFF047857), size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Send WhatsApp to Patient',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textDark,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${widget.patientName} • $recipientLabel',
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
                      key: const Key('doctor_appt_wa_close_btn'),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textMuted, size: 20),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: Color(0xFFE2E8F0)),

              // Scrollable WhatsApp Preview Card with Official GS Health Logo
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        key: Key('doctor_appt_wa_preview_card_${widget.appointmentId}'),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE7FFDB),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: const Color(0xFFBBF7D0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Official GS Health Logo Header
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFD1FAE5)),
                              ),
                              child: Center(
                                child: Image.asset(
                                  'assets/gs_health_full_logo.png',
                                  key: Key('doctor_appt_wa_gs_logo_${widget.appointmentId}'),
                                  height: 54,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Text(
                                    'GS HEALTH',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.gsNavy,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SelectableText(
                              _message,
                              key: Key('doctor_appt_wa_message_text_${widget.appointmentId}'),
                              style: const TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF0F172A),
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Secondary Tools: Download Logo PNG + Copy Message
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              key: Key('doctor_appt_wa_download_logo_btn_${widget.appointmentId}'),
                              onPressed: _isDownloadingLogo ? null : _handleDownloadLogo,
                              icon: _isDownloadingLogo
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.download_rounded, size: 15),
                              label: const Text(
                                'Download Logo',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.gsNavy,
                                side: const BorderSide(color: Color(0xFFCBD5E1)),
                                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              key: Key('doctor_appt_wa_copy_btn_${widget.appointmentId}'),
                              onPressed: _handleCopyMessage,
                              icon: const Icon(Icons.copy_rounded, size: 15),
                              label: const Text(
                                'Copy Message',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.gsNavy,
                                side: const BorderSide(color: Color(0xFFCBD5E1)),
                                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                        ],
                      ),

                      if (_feedbackBanner != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: _isErrorBanner ? const Color(0xFFFEF2F2) : const Color(0xFFECFDF5),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _isErrorBanner ? const Color(0xFFFECACA) : const Color(0xFFA7F3D0),
                            ),
                          ),
                          child: Text(
                            _feedbackBanner!,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: _isErrorBanner ? AppTheme.gsRed : const Color(0xFF047857),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Footer: Primary Send Direct in WhatsApp button
              const Divider(height: 1, color: Color(0xFFE2E8F0)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: SizedBox(
                  height: 42,
                  child: ElevatedButton.icon(
                    key: Key('doctor_appt_wa_send_btn_${widget.appointmentId}'),
                    onPressed: _handleOpenWhatsApp,
                    icon: const Icon(Icons.send_rounded, size: 16),
                    label: Text(
                      _digits.isNotEmpty
                          ? 'Open WhatsApp (+$_digits)'
                          : 'Open WhatsApp',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF047857),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
