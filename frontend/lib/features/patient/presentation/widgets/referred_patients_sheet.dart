import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/constants/booking_rules_config.dart';
import '../../../../core/l10n/patient_locale_service.dart';
import '../../../../core/models/referral_model.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/referral_details_sheet.dart';
import '../../../../core/widgets/single_line_phone_text.dart';
import '../../../../core/services/api_service.dart';
import 'refer_patient_flow_dialog.dart';

class ReferredPatientsSheet extends StatefulWidget {
  final String initialDoctorTab;
  final VoidCallback? onReferPatient;

  /// Optional test hook to capture tel: dialer launches in widget tests.
  static Future<bool> Function(String phone, String label)? debugPhoneCallOverride;

  const ReferredPatientsSheet({
    super.key,
    this.initialDoctorTab = 'received',
    this.onReferPatient,
  });

  static Future<void> show(
    BuildContext context, {
    String initialDoctorTab = 'received',
    VoidCallback? onReferPatient,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => ReferredPatientsSheet(
        initialDoctorTab: initialDoctorTab,
        onReferPatient: onReferPatient,
      ),
    );
  }

  @override
  State<ReferredPatientsSheet> createState() => _ReferredPatientsSheetState();
}

class _ReferredPatientsSheetState extends State<ReferredPatientsSheet> {
  final PatientProblemService _patientService = PatientProblemService();
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _updatingReferralIds = {};
  String _searchQuery = '';
  String _statusFilter = 'All'; // 'All', 'Pending', 'Accepted', 'Contacted', 'Completed', 'Rejected'
  late String _doctorTab; // 'received' | 'sent'

  bool _isCallablePhone(String raw) =>
      raw.replaceAll(RegExp(r'\D'), '').length >= 7;

  String _formatPhoneForDisplay(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('+') ? trimmed : '+91 $trimmed';
  }

  String _firstCallablePhone(Iterable<String?> candidates) {
    for (final c in candidates) {
      final s = (c ?? '').trim();
      if (_isCallablePhone(s)) return s;
    }
    return '';
  }

  /// Resolves the receiving doctor's (or receiving clinic's, for clinic-only referrals)
  /// contact details strictly by `doctorId` / `clinicId` — NEVER using the patient's
  /// or referrer's phone number.
  ({
    String phone,
    String label,
    bool isClinicTarget,
    bool hasCallablePhone,
    String unavailableMessage,
  }) _resolveReceivingContact(PatientReferral ref) {
    final receivingDoctorId = ref.doctorId.trim();
    final receivingClinicId = ref.clinicId.trim();
    final hasAssignedDoctor = receivingDoctorId.isNotEmpty;
    final isClinicDirectedOnly = !hasAssignedDoctor &&
        (ref.destinationType.trim().toLowerCase() == 'clinic' ||
            receivingClinicId.isNotEmpty);

    if (hasAssignedDoctor) {
      DoctorModel? matchedDoctor;
      for (final d in _patientService.allDoctors) {
        if (d.id.trim() == receivingDoctorId ||
            (d.userId.trim().isNotEmpty && d.userId.trim() == receivingDoctorId)) {
          matchedDoctor = d;
          break;
        }
      }

      final resolvedPhone = _firstCallablePhone([
        ref.doctorPhone,
        matchedDoctor?.clinicPhone,
        matchedDoctor?.phone,
      ]);
      final resolvedLabel = ref.doctorName.trim().isNotEmpty &&
              ref.doctorName.trim().toLowerCase() != 'any available specialist'
          ? ref.doctorName.trim()
          : (matchedDoctor?.name.trim().isNotEmpty == true
              ? matchedDoctor!.name.trim()
              : 'Receiving Doctor');

      return (
        phone: resolvedPhone,
        label: resolvedLabel,
        isClinicTarget: false,
        hasCallablePhone: resolvedPhone.isNotEmpty,
        unavailableMessage: 'Doctor phone not available',
      );
    }

    if (isClinicDirectedOnly) {
      ClinicModel? matchedClinic;
      if (receivingClinicId.isNotEmpty) {
        for (final c in _patientService.allClinics) {
          if (c.id.trim() == receivingClinicId) {
            matchedClinic = c;
            break;
          }
        }
      }

      final resolvedPhone = _firstCallablePhone([
        ref.destinationClinicPhone,
        matchedClinic?.phone,
      ]);
      final resolvedLabel = ref.effectiveDestinationClinicName.isNotEmpty
          ? ref.effectiveDestinationClinicName
          : (matchedClinic?.clinicName.trim().isNotEmpty == true
              ? matchedClinic!.clinicName.trim()
              : 'Receiving Clinic');

      return (
        phone: resolvedPhone,
        label: resolvedLabel,
        isClinicTarget: true,
        hasCallablePhone: resolvedPhone.isNotEmpty,
        unavailableMessage: 'Clinic phone not available',
      );
    }

    // Legacy referral without explicit doctorId/clinicId
    final isClinicDest = ref.destinationType.trim().toLowerCase() == 'clinic';
    final fallbackPhone = _firstCallablePhone(
      isClinicDest ? [ref.destinationClinicPhone] : [ref.doctorPhone],
    );
    final fallbackLabel = isClinicDest
        ? (ref.effectiveDestinationClinicName.isNotEmpty
            ? ref.effectiveDestinationClinicName
            : 'Receiving Clinic')
        : (ref.doctorName.trim().isNotEmpty
            ? ref.doctorName.trim()
            : 'Receiving Doctor');
    return (
      phone: fallbackPhone,
      label: fallbackLabel,
      isClinicTarget: isClinicDest,
      hasCallablePhone: fallbackPhone.isNotEmpty,
      unavailableMessage:
          isClinicDest ? 'Clinic phone not available' : 'Doctor phone not available',
    );
  }

  Future<void> _callReceivingContact(PatientReferral ref) async {
    final target = _resolveReceivingContact(ref);
    if (!target.hasCallablePhone) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${target.unavailableMessage}.'),
          backgroundColor: const Color(0xFF475569),
        ),
      );
      return;
    }
    final cleaned = target.phone.replaceAll(RegExp(r'[^0-9+]'), '').trim();
    if (!_isCallablePhone(cleaned)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${target.unavailableMessage}.'),
          backgroundColor: const Color(0xFF475569),
        ),
      );
      return;
    }
    final override = ReferredPatientsSheet.debugPhoneCallOverride;
    if (override != null) {
      await override(cleaned, target.label);
      return;
    }
    final launched = await launchUrl(Uri(scheme: 'tel', path: cleaned));
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to place call to $cleaned.'),
          backgroundColor: const Color(0xFF475569),
        ),
      );
    }
  }

  Future<void> _callReferredPatient(PatientReferral ref) async {
    final rawPhone = ref.referredPatientMobile.trim();
    if (!ref.hasCallablePatientPhone) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Patient phone number is not available.'),
          backgroundColor: Color(0xFF475569),
        ),
      );
      return;
    }
    final cleaned = rawPhone.replaceAll(RegExp(r'[^0-9+]'), '').trim();
    if (cleaned.replaceAll(RegExp(r'\D'), '').length < 7) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Patient phone number is not available.'),
          backgroundColor: Color(0xFF475569),
        ),
      );
      return;
    }
    final override = ReferredPatientsSheet.debugPhoneCallOverride;
    if (override != null) {
      await override(cleaned, ref.referredPatientName);
      return;
    }
    final launched = await launchUrl(Uri(scheme: 'tel', path: cleaned));
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to place call to $cleaned.'),
          backgroundColor: const Color(0xFF475569),
        ),
      );
    }
  }

  String _formatPatientPhoneDisplay(PatientReferral ref) {
    if (!ref.hasCallablePatientPhone) {
      return 'Patient phone not available';
    }
    final raw = ref.referredPatientMobile.trim();
    return raw.startsWith('+') ? raw : '+91 $raw';
  }

  bool get _isDoctorSession {
    final role = (SessionService().currentSession?.role ?? '').trim().toLowerCase();
    if (role == 'patient') return false;
    return _patientService.currentDoctor != null || role == 'dentist' || role == 'doctor';
  }

  bool _canDoctorActOnReferral(PatientReferral ref) {
    if (!_isDoctorSession) return false;
    final doc = _patientService.currentDoctor;
    final sessUserId = (SessionService().currentSession?.userId ?? '').trim();
    final myDocIds = <String>{
      if (doc != null && doc.id.trim().isNotEmpty) doc.id.trim(),
      if (doc != null && doc.userId.trim().isNotEmpty) doc.userId.trim(),
      if (sessUserId.isNotEmpty) sessUserId,
    };
    final targetDocId = ref.doctorId.trim();
    if (targetDocId.isNotEmpty && myDocIds.contains(targetDocId)) {
      return true;
    }
    return _patientService.doctorReceivedPatientReferrals.any(
      (r) => r.id.isNotEmpty && r.id == ref.id,
    );
  }

  Future<void> _refreshReferrals() async {
    await _patientService.syncReferralsFromApi();
    if (_isDoctorSession) {
      await _patientService.syncDoctorReferralsFromApi();
    }
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _doctorTab = widget.initialDoctorTab.trim().toLowerCase() == 'sent'
        ? 'sent'
        : 'received';
    _patientService.syncReferralsFromApi();
    if (_patientService.allDoctors.isEmpty) {
      unawaited(_patientService.syncDoctorsFromApi());
    }
    if (_patientService.allClinics.isEmpty) {
      unawaited(_patientService.syncClinicsFromApi());
    }
    if (_isDoctorSession) {
      _patientService.syncDoctorReferralsFromApi();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _buildReferralWhatsAppMessage(PatientReferral ref) {
    DoctorModel? doc;
    for (final d in _patientService.allDoctors) {
      if (ref.doctorId.isNotEmpty && (d.id == ref.doctorId || d.userId == ref.doctorId)) {
        doc = d;
        break;
      }
      final cleanRefDoc = ref.doctorName.replaceAll('Dr.', '').replaceAll('Dr. ', '').trim().toLowerCase();
      final cleanD = d.name.replaceAll('Dr.', '').replaceAll('Dr. ', '').trim().toLowerCase();
      if (cleanRefDoc.isNotEmpty && cleanRefDoc != 'specialist' && cleanRefDoc != 'doctor' && (cleanD.contains(cleanRefDoc) || cleanRefDoc.contains(cleanD))) {
        doc = d;
        break;
      }
    }

    String rawDocName = '';
    if (doc != null && doc.name.trim().isNotEmpty && doc.name != 'Dr. Specialist' && doc.name != 'Doctor') {
      rawDocName = doc.name.trim();
    } else if (ref.doctorName.trim().isNotEmpty && ref.doctorName != 'Dr. Specialist' && ref.doctorName != 'Doctor') {
      rawDocName = ref.doctorName.trim();
    } else if (doc != null && doc.name.trim().isNotEmpty) {
      rawDocName = doc.name.trim();
    } else {
      rawDocName = ref.doctorName.trim().isNotEmpty ? ref.doctorName.trim() : 'Specialist Doctor';
    }

    while (rawDocName.toLowerCase().startsWith('dr. dr.') || 
           rawDocName.toLowerCase().startsWith('dr. dr ') || 
           rawDocName.toLowerCase().startsWith('dr dr ')) {
      rawDocName = rawDocName.substring(3).trim();
      if (rawDocName.startsWith('.')) rawDocName = rawDocName.substring(1).trim();
    }
    final docName = (rawDocName.toLowerCase().startsWith('dr.') || rawDocName.toLowerCase().startsWith('dr '))
        ? rawDocName
        : 'Dr. $rawDocName';

    final specialty = (doc?.specialty.isNotEmpty == true && doc!.specialty != 'General Dentistry')
        ? doc.specialty
        : (ref.requiredSpecialist.isNotEmpty ? ref.requiredSpecialist : (doc?.specialty ?? 'Medical Specialist'));
    final qual = (doc?.qualification.isNotEmpty == true && doc!.qualification != 'BDS, MDS') ? ' (${doc.qualification})' : '';
    final clinic = (doc?.clinicName.isNotEmpty == true && doc!.clinicName != 'GS HEALTH Partner Clinic' && doc.clinicName != 'DentaGuru Partner Clinic')
        ? doc.clinicName
        : (ref.doctorClinicName.isNotEmpty ? ref.doctorClinicName : (doc?.clinicName.isNotEmpty == true ? doc!.clinicName : ''));

    final locationParts = [
      if (doc?.clinicAddress.isNotEmpty == true) doc!.clinicAddress else if (ref.doctorLocation.isNotEmpty) ref.doctorLocation,
      if (doc?.city.isNotEmpty == true) doc!.city else if (ref.doctorCity.isNotEmpty) ref.doctorCity,
      if (doc?.pincode.isNotEmpty == true) 'PIN: ${doc!.pincode}' else if (ref.doctorPincode.isNotEmpty) 'PIN: ${ref.doctorPincode}',
    ].where((s) => s.trim().isNotEmpty).toList();

    final fullAddress = locationParts.join(', ');

    String mapUrl = '';
    if (doc != null && doc.latitude != null && doc.longitude != null) {
      mapUrl = 'https://maps.google.com/?q=${doc.latitude},${doc.longitude}';
    } else {
      final mapQueryParts = [
        if (clinic.isNotEmpty && clinic != 'GS HEALTH Partner Clinic' && clinic != 'DentaGuru Partner Clinic') clinic,
        if (doc?.clinicAddress.isNotEmpty == true) doc!.clinicAddress else if (ref.doctorLocation.isNotEmpty) ref.doctorLocation,
        if (doc?.city.isNotEmpty == true) doc!.city else if (ref.doctorCity.isNotEmpty) ref.doctorCity,
        if (doc?.pincode.isNotEmpty == true) doc!.pincode else if (ref.doctorPincode.isNotEmpty) ref.doctorPincode,
      ].where((s) => s.trim().isNotEmpty).toList();

      final mapQuery = mapQueryParts.join(', ');
      if (mapQuery.isNotEmpty) {
        mapUrl = 'https://maps.google.com/?q=${Uri.encodeComponent(mapQuery)}';
      }
    }

    final docPhone = (doc?.phone.isNotEmpty == true) ? doc!.phone : (ref.doctorPhone.isNotEmpty ? ref.doctorPhone : '');

    final buffer = StringBuffer();
    buffer.writeln('Hi ${ref.referredPatientName},');
    buffer.writeln();
    buffer.writeln('I have referred you to *$docName*$qual on GS HEALTH for your healthcare consultation.');
    buffer.writeln();
    buffer.writeln('👨‍⚕️ *Doctor & Clinic Details:*');
    buffer.writeln('• *Doctor:* $docName');
    buffer.writeln('• *Specialty:* $specialty');
    if (clinic.isNotEmpty) buffer.writeln('• *Clinic:* $clinic');
    if (docPhone.isNotEmpty) buffer.writeln('• *Doctor Mobile:* +91 $docPhone');
    if (fullAddress.isNotEmpty) buffer.writeln('• *Address:* $fullAddress');
    if (mapUrl.isNotEmpty) buffer.writeln('• 📍 *Location Map:* $mapUrl');
    if (doc != null && doc.experienceYears > 0) buffer.writeln('• *Experience:* ${doc.experienceYears}+ Years (${doc.rating} ⭐)');
    if (ref.clinicalComplaint.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('📋 *Clinical Reason / Diagnosis:* ${ref.clinicalComplaint}');
    }
    buffer.writeln();
    buffer.writeln('You can reach out directly to the clinic or doctor to schedule your appointment. Wishing you the best of health!');

    return buffer.toString();
  }

  Future<void> _confirmDeleteReferral(BuildContext context, PatientReferral ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.delete_forever_rounded, color: Color(0xFFFE3434), size: 22),
            const SizedBox(width: 8),
            Text(_tr('delete_referral', 'Delete Referral'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Are you sure you want to delete the referral for ${ref.referredPatientName} to ${ref.doctorName}? This action cannot be undone.',
          style: const TextStyle(fontSize: 13, color: AppTheme.textMedium),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFE3434),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: Text(_tr('delete', 'Delete'), style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('🗑️ Referral for ${ref.referredPatientName} deleted'),
          backgroundColor: const Color(0xFFFE3434),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
      await _patientService.deletePatientReferral(ref.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _handleAcceptReferral(PatientReferral ref) async {
    if (ref.id.isEmpty || _updatingReferralIds.contains(ref.id)) return;
    setState(() => _updatingReferralIds.add(ref.id));
    final ok = await _patientService.acceptPatientReferralByDoctor(ref.id);
    if (ok) {
      unawaited(_patientService.syncDoctorReferralsFromApi());
      unawaited(_patientService.syncReferralsFromApi());
    }
    if (!mounted) return;
    setState(() => _updatingReferralIds.remove(ref.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Referral accepted for ${ref.referredPatientName}.'
              : 'Could not accept referral. Please try again.',
        ),
        backgroundColor: ok ? const Color(0xFF012A58) : const Color(0xFFFE3434),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _confirmDeclineReferral(PatientReferral ref) async {
    if (ref.id.isEmpty || _updatingReferralIds.contains(ref.id)) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _DeclineReferralDialog(
        patientName: ref.referredPatientName,
        doctorName: ref.doctorName,
      ),
    );

    if (reason == null || !mounted) return;
    setState(() => _updatingReferralIds.add(ref.id));
    final ok = await _patientService.rejectPatientReferralByDoctor(
      ref.id,
      rejectionReason: reason,
    );
    if (ok) {
      unawaited(_patientService.syncDoctorReferralsFromApi());
      unawaited(_patientService.syncReferralsFromApi());
    }
    if (!mounted) return;
    setState(() => _updatingReferralIds.remove(ref.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Referral declined for ${ref.referredPatientName}.'
              : 'Could not decline referral. Please try again.',
        ),
        backgroundColor: ok ? const Color(0xFF012A58) : const Color(0xFFFE3434),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleUpdateStatus(PatientReferral ref, String status) async {
    if (ref.id.isEmpty || _updatingReferralIds.contains(ref.id)) return;
    if (status.trim().toLowerCase() == 'completed') {
      final rawDate = ref.appointmentDate.trim().isNotEmpty
          ? ref.appointmentDate
          : ref.preferredAppointmentDate;
      final rawTime = ref.appointmentTime.trim().isNotEmpty
          ? ref.appointmentTime
          : ref.preferredAppointmentTime;
      final timeCheck = BookingRulesConfig.validateCanMarkCompleted(
        rawDate: rawDate,
        rawTime: rawTime,
      );
      if (!timeCheck.allowed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(timeCheck.message),
            backgroundColor: const Color(0xFFFE3434),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }
    setState(() => _updatingReferralIds.add(ref.id));
    final ok = await _patientService.updatePatientReferralStatus(ref.id, status: status);
    if (ok) {
      if (status.trim().toLowerCase() == 'completed') {
        unawaited(_patientService.syncAppointmentsFromApi());
      }
      unawaited(_patientService.syncDoctorReferralsFromApi());
      unawaited(_patientService.syncReferralsFromApi());
    }
    if (!mounted) return;
    setState(() => _updatingReferralIds.remove(ref.id));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Referral marked $status for ${ref.referredPatientName}.'
              : 'Could not update referral status. Please try again.',
        ),
        backgroundColor: ok ? const Color(0xFF012A58) : const Color(0xFFFE3434),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _tr(String key, String fallback) =>
      _isDoctorSession ? fallback : PatientLocaleService().t(key);

  @override
  Widget build(BuildContext context) {
    if (!_isDoctorSession) {
      return PatientLocaleScope(
        child: Builder(builder: (ctx) => _buildSheetBody(ctx)),
      );
    }
    return _buildSheetBody(context);
  }

  Widget _buildSheetBody(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const primaryColor = Color(0xFFFE3434);

    return AnimatedBuilder(
      animation: _patientService,
      builder: (context, _) {
        final doctorSentList = _isDoctorSession
            ? _patientService.myCreatedPatientReferrals
            : const <PatientReferral>[];
        final allCreated = _isDoctorSession
            ? (_doctorTab == 'sent'
                ? doctorSentList
                : const <PatientReferral>[])
            : _patientService.myCreatedPatientReferrals;
        final allReceived = _isDoctorSession
            ? const <PatientReferral>[]
            : _patientService.receivedForMePatientReferrals;
        final doctorReceivedList = _isDoctorSession
            ? _patientService.doctorReceivedPatientReferrals
            : const <PatientReferral>[];
        final allDoctorReceived = _isDoctorSession
            ? (_doctorTab == 'received'
                ? doctorReceivedList
                : const <PatientReferral>[])
            : const <PatientReferral>[];
        final isDoctorSentView = _isDoctorSession && _doctorTab == 'sent';
        final seenKeys = <String>{};
        final combinedList = <PatientReferral>[];
        for (final r in [...allDoctorReceived, ...allReceived, ...allCreated]) {
          final key = r.id.isNotEmpty ? r.id : '${r.referredPatientMobile}_${r.doctorId}';
          if (seenKeys.add(key)) {
            combinedList.add(r);
          }
        }
        if (isDoctorSentView) {
          combinedList.sort((a, b) => b.referralDate.compareTo(a.referralDate));
        }

        // Filter based on search query
        final filteredList = combinedList.where((ref) {
          if (_statusFilter == 'Pending' && ref.status != 'Pending') return false;
          if (_statusFilter == 'Accepted' && ref.status != 'Accepted') return false;
          if (_statusFilter == 'Contacted' && ref.status != 'Contacted') return false;
          if (_statusFilter == 'Completed' && ref.status != 'Completed') return false;
          if (_statusFilter == 'Rejected' && ref.status != 'Rejected') return false;

          if (_searchQuery.isEmpty) return true;
          final q = _searchQuery.toLowerCase();
          final refId = ref.id.toLowerCase();
          final displayRefId = ref.displayReferralId.toLowerCase();
          final patName = ref.referredPatientName.toLowerCase();
          final patMobile = ref.referredPatientMobile.toLowerCase();
          final docName = ref.doctorName.toLowerCase();
          final specialty = ref.requiredSpecialist.toLowerCase();
          final clinic = ref.doctorClinicName.toLowerCase();
          final city = ref.referredPatientCity.toLowerCase();
          final complaint = ref.clinicalComplaint.toLowerCase();

          return refId.contains(q) ||
              displayRefId.contains(q) ||
              patName.contains(q) ||
              patMobile.contains(q) ||
              docName.contains(q) ||
              specialty.contains(q) ||
              clinic.contains(q) ||
              city.contains(q) ||
              complaint.contains(q);
        }).toList();

        final mq = MediaQuery.of(context);
        final kbBottom = mq.viewInsets.bottom;
        return Container(
          margin: EdgeInsets.only(bottom: kbBottom),
          height: (mq.size.height - kbBottom).clamp(320.0, mq.size.height * 0.9),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 20,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                // Top Drag Handle
                Container(
                margin: const EdgeInsets.only(top: 12, bottom: 6),
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),

              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 16, 12),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: primaryColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.groups_rounded, color: primaryColor, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _isDoctorSession
                                      ? 'Referred Patients'
                                      : PatientLocaleService().t('my_referrals'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: primaryColor.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '${combinedList.length}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: primaryColor,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _isDoctorSession
                                ? (isDoctorSentView
                                    ? 'Referrals you sent to specialist doctors'
                                    : 'Referrals assigned to you')
                                : 'All patients referred to specialized healthcare',
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white60 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('referred_sheet_refresh_btn'),
                      tooltip: 'Refresh referrals',
                      icon: Icon(Icons.refresh_rounded, color: isDark ? Colors.white70 : AppTheme.gsNavy),
                      onPressed: _refreshReferrals,
                    ),
                    IconButton(
                      icon: Icon(Icons.close_rounded, color: isDark ? Colors.white60 : Colors.black54),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              if (_isDoctorSession)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            key: const Key('referred_sheet_tab_received'),
                            borderRadius: BorderRadius.circular(9),
                            onTap: () => setState(() {
                              _doctorTab = 'received';
                              _statusFilter = 'All';
                            }),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _doctorTab == 'received'
                                    ? const Color(0xFF012A58)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'Received (${doctorReceivedList.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: _doctorTab == 'received'
                                      ? Colors.white
                                      : (isDark ? Colors.white70 : const Color(0xFF334155)),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: InkWell(
                            key: const Key('referred_sheet_tab_sent'),
                            borderRadius: BorderRadius.circular(9),
                            onTap: () => setState(() {
                              _doctorTab = 'sent';
                              _statusFilter = 'All';
                            }),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              decoration: BoxDecoration(
                                color: _doctorTab == 'sent'
                                    ? const Color(0xFF012A58)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                'Sent (${doctorSentList.length})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: _doctorTab == 'sent'
                                      ? Colors.white
                                      : (isDark ? Colors.white70 : const Color(0xFF334155)),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Search Box & Action Row
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 42,
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: TextField(
                          controller: _searchController,
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                            fontWeight: FontWeight.w500,
                          ),
                          onChanged: (val) => setState(() => _searchQuery = val.trim()),
                          decoration: InputDecoration(
                            hintText: 'Search patient, doctor, phone, city...',
                            hintStyle: TextStyle(
                              fontSize: 12.5,
                              color: isDark ? Colors.white38 : Colors.black38,
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 18,
                              color: isDark ? Colors.white54 : Colors.black45,
                            ),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 16),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() => _searchQuery = '');
                                    },
                                  )
                                : null,
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                      label: Text(_tr('refer_new', 'Refer New'),
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF012A58),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        elevation: 0,
                      ),
                      onPressed: () {
                        Navigator.pop(context);
                        ReferPatientFlowDialog.show(
                          context,
                          isDentistMode: _isDoctorSession,
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Filter Chips
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    children: [
                      _buildFilterChip('All', combinedList.length, isDark),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        'Pending',
                        combinedList.where((r) => r.status == 'Pending').length,
                        isDark,
                        label: 'Pending',
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        'Accepted',
                        combinedList.where((r) => r.status == 'Accepted').length,
                        isDark,
                        label: 'Accepted',
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        'Rejected',
                        combinedList.where((r) => r.status == 'Rejected').length,
                        isDark,
                        label: 'Rejected',
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        'Completed',
                        combinedList.where((r) => r.status == 'Completed').length,
                        isDark,
                        label: 'Completed',
                      ),
                      const SizedBox(width: 6),
                      _buildFilterChip(
                        'Contacted',
                        combinedList.where((r) => r.status == 'Contacted').length,
                        isDark,
                        label: 'Contacted',
                      ),
                    ],
                  ),
                ),
              ),

              const Divider(height: 1, thickness: 1),

              // Referral Cards List
              Expanded(
                child: filteredList.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: primaryColor.withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.people_outline_rounded,
                                  size: 40,
                                  color: primaryColor,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                _searchQuery.isNotEmpty
                                    ? 'No referrals matching "$_searchQuery"'
                                    : (isDoctorSentView
                                        ? 'No referrals sent yet.'
                                        : 'No referred patients found'),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _searchQuery.isNotEmpty
                                    ? 'Try checking for typos or clear your search query.'
                                    : (isDoctorSentView
                                        ? 'Referrals you send to specialist doctors will appear here with live status updates.'
                                        : 'You haven\'t referred any patients yet. Help a friend or family member get connected to expert doctors.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark ? Colors.white60 : Colors.black54,
                                ),
                              ),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                icon: const Icon(Icons.person_add_alt_1_rounded, size: 16, color: Colors.white),
                                label: const Text(
                                  'Refer a Patient Now',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: primaryColor,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                ),
                                onPressed: () {
                                  Navigator.pop(context);
                                  if (widget.onReferPatient != null) {
                                    widget.onReferPatient!.call();
                                  } else {
                                    ReferPatientFlowDialog.show(
                                      context,
                                      isDentistMode: _isDoctorSession,
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        color: AppTheme.gsNavy,
                        onRefresh: _refreshReferrals,
                        child: ListView.builder(
                          physics: const BouncingScrollPhysics(
                            parent: AlwaysScrollableScrollPhysics(),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          itemCount: filteredList.length,
                          itemBuilder: (context, index) {
                            final ref = filteredList[index];
                            return _buildReferralCard(
                              ref,
                              isDark,
                              isReadOnlySentView: isDoctorSentView,
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }

  Widget _buildFilterChip(String key, int count, bool isDark, {String? label}) {
    final isSelected = _statusFilter == key;
    final displayLabel = label ?? key;

    return InkWell(
      onTap: () => setState(() => _statusFilter = key),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFFFE3434).withValues(alpha: 0.14)
              : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? const Color(0xFFFE3434) : Colors.transparent,
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              displayLabel,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected
                    ? const Color(0xFFFE3434)
                    : (isDark ? Colors.white70 : Colors.black87),
              ),
            ),
            const SizedBox(width: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: isSelected ? const Color(0xFFFE3434) : (isDark ? Colors.white24 : Colors.black12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReferralCard(
    PatientReferral ref,
    bool isDark, {
    bool isReadOnlySentView = false,
  }) {
    final normalizedStatus = ref.status.trim().toLowerCase();
    final isPending = normalizedStatus == 'pending';
    final isAccepted = normalizedStatus == 'accepted';
    final isRejected = normalizedStatus == 'rejected' || normalizedStatus == 'declined';
    final isContacted = normalizedStatus == 'contacted';
    final isCompleted = normalizedStatus == 'completed';
    final isKnownStatus = isPending || isAccepted || isRejected || isContacted || isCompleted;
    final canDoctorAct =
        isReadOnlySentView ? false : _canDoctorActOnReferral(ref);

    final statusColor = isAccepted || isCompleted
        ? const Color(0xFF047857)
        : (isContacted
            ? const Color(0xFF0369A1)
            : (isRejected
                ? const Color(0xFFFE3434)
                : (isPending ? const Color(0xFFB45309) : const Color(0xFF475569))));
    final statusBg = isAccepted || isCompleted
        ? const Color(0x14047857)
        : (isContacted
            ? const Color(0x140369A1)
            : (isRejected
                ? const Color(0x14FE3434)
                : (isPending ? const Color(0x1AF59E0B) : const Color(0x14475569))));
    final statusLabel = isAccepted
        ? 'Accepted'
        : (isContacted
            ? 'Contacted'
            : (isCompleted
                ? 'Completed'
                : (isRejected
                    ? 'Rejected'
                    : (isPending
                        ? 'Pending'
                        : (ref.status.trim().isNotEmpty ? ref.status.trim() : 'Unknown')))));
    final statusDescription = isAccepted
        ? 'Doctor accepted the referral'
        : (isContacted
            ? 'Doctor contacted the patient'
            : (isCompleted
                ? 'Referral process completed'
                : (isRejected
                    ? 'Doctor rejected the referral'
                    : (isKnownStatus ? 'Waiting for doctor response' : 'Status update received'))));

    final cardWidget = Container(
      key: Key('referred_sheet_card_${ref.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: (isAccepted || isCompleted)
              ? const Color(0x40012A58)
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: const Color(0xFFFE3434).withValues(alpha: 0.12),
                      child: Text(
                        ref.referredPatientName.isNotEmpty
                            ? ref.referredPatientName[0].toUpperCase()
                            : 'P',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFFE3434),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            ref.referredPatientName,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            () {
                              const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
                              final dt = ref.referralDate;
                              final dateStr = '${dt.day} ${months[dt.month - 1]}, ${dt.year}';
                              return 'ID: ${ref.displayReferralId} • $dateStr';
                            }(),
                            key: Key('patient_referral_id_date_${ref.id}'),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.gsNavy,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  _formatPatientPhoneDisplay(ref),
                                  key: Key('referred_sheet_patient_phone_${ref.id}'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: ref.hasCallablePatientPhone ? FontWeight.w600 : FontWeight.w500,
                                    color: ref.hasCallablePatientPhone
                                        ? (isDark ? Colors.white70 : const Color(0xFF334155))
                                        : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (_isDoctorSession && !isReadOnlySentView) ...[
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: ref.hasCallablePatientPhone
                                      ? 'Call ${ref.referredPatientName}'
                                      : 'Patient phone number is not available',
                                  child: InkWell(
                                    key: Key('referred_sheet_call_patient_${ref.id}'),
                                    onTap: ref.hasCallablePatientPhone
                                        ? () => _callReferredPatient(ref)
                                        : null,
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                      decoration: BoxDecoration(
                                        color: ref.hasCallablePatientPhone
                                            ? const Color(0xFFFE3434).withValues(alpha: 0.1)
                                            : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.call_rounded,
                                            size: 11.5,
                                            color: ref.hasCallablePatientPhone
                                                ? const Color(0xFFFE3434)
                                                : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                                          ),
                                          const SizedBox(width: 3),
                                          Text(
                                            _tr('call', 'Call'),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: ref.hasCallablePatientPhone
                                                  ? const Color(0xFFFE3434)
                                                  : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (ref.referredPatientEmail.isNotEmpty ||
                              (ref.referredPatientAge.isNotEmpty &&
                                  ref.referredPatientAge.toLowerCase() != 'not specified') ||
                              (ref.referredPatientGender.isNotEmpty &&
                                  ref.referredPatientGender.toLowerCase() != 'not specified'))
                            Text(
                              [
                                if (ref.referredPatientEmail.isNotEmpty) ref.referredPatientEmail,
                                if (ref.referredPatientAge.isNotEmpty &&
                                    ref.referredPatientAge.toLowerCase() != 'not specified')
                                  '${ref.referredPatientAge} Yrs',
                                if (ref.referredPatientGender.isNotEmpty &&
                                    ref.referredPatientGender.toLowerCase() != 'not specified')
                                  ref.referredPatientGender,
                              ].join(' • '),
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark ? Colors.white60 : Colors.black54,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (ref.referredPatientLocation.isNotEmpty ||
                              ref.referredPatientCity.isNotEmpty ||
                              ref.referredPatientPincode.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                const Icon(Icons.location_on_outlined, size: 12, color: Color(0xFFFE3434)),
                                const SizedBox(width: 3),
                                Expanded(
                                  child: Text(
                                    [
                                      if (ref.referredPatientLocation.isNotEmpty) ref.referredPatientLocation,
                                      if (ref.referredPatientCity.isNotEmpty) ref.referredPatientCity,
                                      if (ref.referredPatientPincode.isNotEmpty) '(${ref.referredPatientPincode})',
                                    ].join(', '),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF012A58),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Container(
                        key: Key('referral_status_badge_${ref.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: statusBg,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          statusLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: statusColor),
                        ),
                      ),
                    ),
                    if (!isReadOnlySentView) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFFE3434)),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        tooltip: _tr('delete_referral', 'Delete Referral'),
                        onPressed: () => _confirmDeleteReferral(context, ref),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)),
          const SizedBox(height: 8),

          if (!isReadOnlySentView)
            // Referred By Source Block (Doctor / Clinic / Patient / Other + Phone + Call)
            Container(
              key: Key('referred_sheet_referrer_section_${ref.id}'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.person_pin_outlined, size: 14, color: Color(0xFF012A58)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Referred By: ${ref.displayReferrerName}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (ref.referrerAccountDeleted) ...[
                      Container(
                        key: Key('referred_sheet_referrer_deleted_badge_${ref.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0x14FE3434),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x40FE3434)),
                        ),
                        child: Text(_tr('account_deleted_badge', 'Account Deleted'),
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFFE3434),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF012A58).withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        ref.normalizedReferrerType,
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF012A58),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Icon(Icons.call_outlined, size: 13, color: isDark ? Colors.white54 : Colors.black54),
                    const SizedBox(width: 6),
                    Expanded(
                      child: SingleLinePhoneText(
                        ref.displayReferrerPhone,
                        label: 'Referrer Phone: ',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : const Color(0xFF475569),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          Row(
            children: [
              const Icon(Icons.medical_services_outlined, size: 14, color: Color(0xFF012A58)),
              const SizedBox(width: 6),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        isReadOnlySentView
                            ? 'Referred To: ${ref.doctorName} • ${ref.displayDoctorSpecialty}'
                            : '${ref.doctorName} • ${ref.displayDoctorSpecialty}',
                        key: isReadOnlySentView
                            ? Key('referred_sheet_sent_to_${ref.id}')
                            : null,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (ref.doctorAccountDeleted) ...[
                      const SizedBox(width: 6),
                      Container(
                        key: Key('referred_sheet_doctor_deleted_badge_${ref.id}'),
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0x14FE3434),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x40FE3434)),
                        ),
                        child: Text(_tr('account_deleted_badge', 'Account Deleted'),
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFFE3434),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.local_hospital_outlined, size: 14, color: isDark ? Colors.white54 : Colors.black45),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    ref.doctorClinicName.isNotEmpty ? ref.doctorClinicName : 'GS HEALTH Partner Clinic',
                    if (ref.doctorLocation.isNotEmpty || ref.doctorCity.isNotEmpty || ref.doctorPincode.isNotEmpty)
                      [
                        if (ref.doctorLocation.isNotEmpty) ref.doctorLocation,
                        if (ref.doctorCity.isNotEmpty) ref.doctorCity,
                        if (ref.doctorPincode.isNotEmpty) ref.doctorPincode,
                      ].join(', ')
                  ].join(' • '),
                  style: TextStyle(fontSize: 11, color: isDark ? Colors.white60 : Colors.black54),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),

          if (!_isDoctorSession || isReadOnlySentView) ...[
            const SizedBox(height: 6),
            Builder(
              builder: (context) {
                final target = _resolveReceivingContact(ref);
                final contactLabel = target.isClinicTarget ? 'Clinic Phone: ' : 'Doctor Phone: ';
                return Row(
                  children: [
                    Icon(
                      Icons.phone_in_talk_outlined,
                      size: 14,
                      color: target.hasCallablePhone
                          ? const Color(0xFF012A58)
                          : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        target.hasCallablePhone
                            ? '$contactLabel${_formatPhoneForDisplay(target.phone)}'
                            : target.unavailableMessage,
                        key: Key('referred_sheet_receiving_phone_${ref.id}'),
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: target.hasCallablePhone ? FontWeight.w600 : FontWeight.w500,
                          color: target.hasCallablePhone
                              ? (isDark ? Colors.white70 : const Color(0xFF334155))
                              : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Tooltip(
                      message: target.hasCallablePhone
                          ? 'Call ${target.label}'
                          : target.unavailableMessage,
                      child: InkWell(
                        key: Key('referred_sheet_call_receiving_${ref.id}'),
                        onTap: target.hasCallablePhone
                            ? () => _callReceivingContact(ref)
                            : null,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: target.hasCallablePhone
                                ? const Color(0xFF012A58).withValues(alpha: 0.1)
                                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.call_rounded,
                                size: 12,
                                color: target.hasCallablePhone
                                    ? const Color(0xFF012A58)
                                    : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _tr('call', 'Call'),
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: target.hasCallablePhone
                                      ? const Color(0xFF012A58)
                                      : (isDark ? Colors.white38 : const Color(0xFF94A3B8)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],

          if (ref.clinicalComplaint.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Reason: ${ref.clinicalComplaint}',
              style: TextStyle(
                fontSize: 11,
                color: isDark ? Colors.white70 : Colors.black54,
                fontStyle: FontStyle.italic,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],

          // Read-only status indicator banner for clear referral tracking
          const SizedBox(height: 8),
          Container(
            key: Key('referral_status_banner_${ref.id}'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: statusBg,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Row(
              children: [
                Icon(
                  isAccepted || isCompleted
                      ? Icons.check_circle_outline_rounded
                      : (isRejected
                          ? Icons.cancel_outlined
                          : (isContacted ? Icons.phone_in_talk_outlined : Icons.hourglass_top_rounded)),
                  size: 14,
                  color: statusColor,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '$statusLabel – $statusDescription',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),

          if (isRejected && ref.rejectionReason != null && ref.rejectionReason!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0x14FE3434),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Reason: ${ref.rejectionReason}',
                style: const TextStyle(fontSize: 11, color: Color(0xFFFE3434), fontWeight: FontWeight.w500),
              ),
            ),
          ],

          // Accept / Decline / Status transition actions are strictly restricted to the assigned Doctor
          if (canDoctorAct && !isAccepted && !isRejected && !isContacted && !isCompleted) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: Key('referred_sheet_decline_btn_${ref.id}'),
                    icon: const Icon(Icons.cancel_outlined, size: 15),
                    label: const Text(
                      'Decline',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFFFE3434),
                      side: const BorderSide(color: Color(0x66FE3434)),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: _updatingReferralIds.contains(ref.id)
                        ? null
                        : () => _confirmDeclineReferral(ref),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    key: Key('referred_sheet_accept_btn_${ref.id}'),
                    icon: _updatingReferralIds.contains(ref.id)
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.check_circle_outline_rounded, size: 15, color: Colors.white),
                    label: const Text(
                      'Accept',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF012A58),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      elevation: 0,
                    ),
                    onPressed: _updatingReferralIds.contains(ref.id)
                        ? null
                        : () => _handleAcceptReferral(ref),
                  ),
                ),
              ],
            ),
          ],

          if (canDoctorAct && (isAccepted || isContacted)) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (isAccepted)
                  Expanded(
                    child: OutlinedButton(
                      key: Key('referred_sheet_contacted_btn_${ref.id}'),
                      onPressed: _updatingReferralIds.contains(ref.id)
                          ? null
                          : () => _handleUpdateStatus(ref, 'Contacted'),
                      child: const Text(
                        'Mark Contacted',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                if (isAccepted) const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    key: Key('referred_sheet_completed_btn_${ref.id}'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF012A58),
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _updatingReferralIds.contains(ref.id)
                        ? null
                        : () => _handleUpdateStatus(ref, 'Completed'),
                    child: const Text(
                      'Mark Completed',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                ElevatedButton.icon(
                  icon: const Icon(Icons.chat_rounded, size: 13, color: Colors.white),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 165),
                    child: Text(
                      'WhatsApp ${ref.referredPatientName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFE3434),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  onPressed: () async {
                    String rawPhone = ref.referredPatientMobile.replaceAll(RegExp(r'[^0-9]'), '');
                    if (rawPhone.startsWith('0') && rawPhone.length == 11) {
                      rawPhone = '91${rawPhone.substring(1)}';
                    } else if (rawPhone.length == 10) {
                      rawPhone = '91$rawPhone';
                    }
                    final msg = _buildReferralWhatsAppMessage(ref);
                    final waUrl = Uri.parse(rawPhone.isNotEmpty
                        ? 'https://wa.me/$rawPhone?text=${Uri.encodeComponent(msg)}'
                        : 'https://wa.me/?text=${Uri.encodeComponent(msg)}');
                    try {
                      await launchUrl(waUrl, mode: LaunchMode.externalApplication);
                    } catch (_) {}
                  },
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${ref.referralDate.day}/${ref.referralDate.month}/${ref.referralDate.year}',
                      style: TextStyle(fontSize: 10.5, color: isDark ? Colors.white54 : Colors.black45),
                    ),
                    if (!isReadOnlySentView) ...[
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _confirmDeleteReferral(context, ref),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0x14FE3434),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0x40FE3434)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.delete_outline_rounded, size: 13, color: Color(0xFFFE3434)),
                              const SizedBox(width: 3),
                              Text(_tr('delete', 'Delete'),
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFFE3434)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (!isReadOnlySentView) return cardWidget;
    return InkWell(
      key: Key('referred_sheet_sent_tap_${ref.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () => _openSentReferralDetails(ref),
      child: cardWidget,
    );
  }

  void _openSentReferralDetails(PatientReferral ref) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        PatientReferral activeRef = ref;
        bool requested = false;
        return StatefulBuilder(
          builder: (innerCtx, setSheetState) {
            if (!requested &&
                ref.id.trim().isNotEmpty &&
                SessionService().currentSession != null) {
              requested = true;
              ApiService().fetchReferralById(ref.id).then((res) {
                if (res['success'] == true &&
                    res['referral'] is Map &&
                    innerCtx.mounted) {
                  setSheetState(() {
                    activeRef = PatientReferral.fromJson(
                      Map<String, dynamic>.from(res['referral'] as Map),
                    );
                  });
                }
              }).catchError((_) {});
            }
            return ReferralDetailsContent(
              referral: activeRef,
              scrollKey: Key('sent_referral_details_sheet_${activeRef.id}'),
              onClose: () => Navigator.of(sheetCtx).pop(),
            );
          },
        );
      },
    );
  }
}

class _DeclineReferralDialog extends StatefulWidget {
  final String patientName;
  final String doctorName;

  const _DeclineReferralDialog({
    required this.patientName,
    required this.doctorName,
  });

  @override
  State<_DeclineReferralDialog> createState() => _DeclineReferralDialogState();
}

class _DeclineReferralDialogState extends State<_DeclineReferralDialog> {
  final TextEditingController _reasonController = TextEditingController();

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Row(
        children: [
          Icon(Icons.cancel_outlined, color: Color(0xFFFE3434), size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Decline Referral',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Decline the referral for ${widget.patientName} (${widget.doctorName})?',
            style: const TextStyle(fontSize: 13, color: AppTheme.textMedium),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reasonController,
            maxLines: 2,
            decoration: InputDecoration(
              hintText: 'Reason (optional)',
              hintStyle: const TextStyle(fontSize: 12.5, color: AppTheme.textMuted),
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFFE3434),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          onPressed: () {
            final text = _reasonController.text.trim();
            Navigator.pop(context, text.isNotEmpty ? text : 'Declined');
          },
          child: const Text('Decline', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}
