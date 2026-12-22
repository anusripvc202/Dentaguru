import 'package:flutter/material.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Modal bottom sheet letting a doctor pick an associated patient before issuing
/// an E-Prescription (or when switching patients inside the prescription modal).
///
/// Uses only the logged-in doctor's authorized patients from
/// [PatientProblemService.syncDoctorOwnedPatientsFromApi] and
/// [PatientProblemService.getDentistAssociatedPatients] (never `allPatients`).
class RxPatientSelectorSheet extends StatefulWidget {
  final List<PatientProfile>? initialPatients;
  final String? selectedPatientId;
  final bool syncOnOpen;
  final Future<void> Function()? onSyncPatients;

  const RxPatientSelectorSheet({
    super.key,
    this.initialPatients,
    this.selectedPatientId,
    this.syncOnOpen = true,
    this.onSyncPatients,
  });

  static Future<PatientProfile?> show(
    BuildContext context, {
    List<PatientProfile>? initialPatients,
    String? selectedPatientId,
    bool syncOnOpen = true,
    Future<void> Function()? onSyncPatients,
  }) {
    return showModalBottomSheet<PatientProfile>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => RxPatientSelectorSheet(
        initialPatients: initialPatients,
        selectedPatientId: selectedPatientId,
        syncOnOpen: syncOnOpen,
        onSyncPatients: onSyncPatients,
      ),
    );
  }

  @override
  State<RxPatientSelectorSheet> createState() => _RxPatientSelectorSheetState();
}

class _RxPatientSelectorSheetState extends State<RxPatientSelectorSheet> {
  final PatientProblemService _patientService = PatientProblemService();
  final TextEditingController _searchCtrl = TextEditingController();
  bool _isSyncing = false;
  String? _syncError;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_onSearchChanged);
    if (widget.syncOnOpen) {
      _refreshPatients();
    }
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshPatients() async {
    if (_isSyncing) return;
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    try {
      if (widget.onSyncPatients != null) {
        await widget.onSyncPatients!();
      } else {
        await _patientService.syncDoctorOwnedPatientsFromApi();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _syncError = 'Unable to refresh patients right now.';
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  static bool _isPersistedPatientId(String rawId) {
    final trimmed = rawId.trim();
    if (trimmed.isEmpty) return false;
    if (PatientProblemService.isSyntheticPatientId(trimmed)) return false;
    return true;
  }

  static String _phoneDigits(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 10) return digits.substring(digits.length - 10);
    return digits;
  }

  List<PatientProfile> _collectPatients() {
    final Map<String, PatientProfile> map = {};

    void addCandidate(PatientProfile p) {
      if (p.isAccountDeleted) return;
      if (p.name.trim().isEmpty && p.phone.trim().isEmpty) return;
      final phoneKey = _phoneDigits(p.phone);
      final idKey = p.id.trim();
      final key = phoneKey.isNotEmpty
          ? 'p:$phoneKey'
          : (idKey.isNotEmpty ? 'id:$idKey' : 'n:${p.name.trim().toLowerCase()}');
      final existing = map[key];
      if (existing == null) {
        map[key] = p;
        return;
      }
      // Always prefer a real persisted patient ID over a synthetic/fallback ID.
      final existingReal = _isPersistedPatientId(existing.id);
      final candidateReal = _isPersistedPatientId(p.id);
      if (!existingReal && candidateReal) {
        map[key] = p;
      } else if (existingReal == candidateReal &&
          existing.name.trim().isEmpty &&
          p.name.trim().isNotEmpty) {
        map[key] = p;
      }
    }

    // 1. Authoritative backend-scoped doctor patients (real users.id UUIDs) first.
    if (widget.initialPatients != null) {
      for (final p in widget.initialPatients!) {
        addCandidate(p);
      }
    } else {
      for (final p in _patientService.doctorOwnedPatients) {
        addCandidate(p);
      }
      // 2. Merge associated patients from assignments/appointments/referrals.
      for (final p in _patientService.getDentistAssociatedPatients()) {
        addCandidate(p);
      }
    }

    final list = map.values.toList()
      ..sort((a, b) {
        final aReal = _isPersistedPatientId(a.id) ? 0 : 1;
        final bReal = _isPersistedPatientId(b.id) ? 0 : 1;
        if (aReal != bReal) return aReal.compareTo(bReal);
        return a.name
            .trim()
            .toLowerCase()
            .compareTo(b.name.trim().toLowerCase());
      });
    return list;
  }

  List<PatientProfile> _filterPatients(List<PatientProfile> all) {
    final query = _searchCtrl.text.trim().toLowerCase();
    if (query.isEmpty) return all;
    final queryDigits = query.replaceAll(RegExp(r'\D'), '');
    return all.where((p) {
      final name = p.name.trim().toLowerCase();
      final id = p.id.trim().toLowerCase();
      final phoneRaw = p.phone.trim().toLowerCase();
      final phoneDigits = p.phone.replaceAll(RegExp(r'\D'), '');
      if (name.contains(query)) return true;
      if (id.contains(query)) return true;
      if (phoneRaw.contains(query)) return true;
      if (queryDigits.isNotEmpty && phoneDigits.contains(queryDigits)) {
        return true;
      }
      return false;
    }).toList();
  }

  String _formatPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    if (digits.length == 10) return '+91 $digits';
    if (digits.length == 12 && digits.startsWith('91')) {
      return '+91 ${digits.substring(2)}';
    }
    return raw.trim();
  }

  String _shortPatientId(String rawId) {
    final trimmed = rawId.trim();
    if (trimmed.isEmpty || PatientProblemService.isSyntheticPatientId(trimmed)) {
      return '';
    }
    if (trimmed.length > 10) return trimmed.substring(0, 8).toUpperCase();
    return trimmed.toUpperCase();
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'P';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final allPatients = _collectPatients();
    final filtered = _filterPatients(allPatients);
    final selectedId = (widget.selectedPatientId ?? '').trim();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.82;

    return Container(
      key: const Key('rx_patient_selector_sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.gsNavy.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.people_alt_outlined,
                      color: AppTheme.gsNavy,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Select Patient',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Choose a patient to issue an E-Prescription',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF64748B),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: TextField(
                key: const Key('rx_patient_search_input'),
                controller: _searchCtrl,
                textInputAction: TextInputAction.search,
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF0F172A),
                  fontWeight: FontWeight.w500,
                ),
                decoration: InputDecoration(
                  hintText: 'Search by patient name or mobile number...',
                  hintStyle: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF94A3B8),
                  ),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: Color(0xFF64748B),
                  ),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: _searchCtrl.clear,
                          icon: const Icon(
                            Icons.clear_rounded,
                            size: 18,
                            color: Color(0xFF64748B),
                          ),
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(
                      color: AppTheme.gsNavy,
                      width: 1.4,
                    ),
                  ),
                ),
              ),
            ),
            if (_isSyncing && allPatients.isNotEmpty)
              const LinearProgressIndicator(
                minHeight: 2,
                color: AppTheme.gsNavy,
                backgroundColor: Color(0xFFE2E8F0),
              ),
            if (_syncError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFCD34D)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.wifi_off_rounded,
                        size: 16,
                        color: Color(0xFF92400E),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _syncError!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF92400E),
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TextButton(
                        onPressed: _refreshPatients,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                        ),
                        child: const Text(
                          'Retry',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.gsNavy,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const Divider(height: 1, thickness: 1, color: Color(0xFFE2E8F0)),
            Flexible(
              child: _isSyncing && allPatients.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    )
                  : filtered.isEmpty
                      ? Padding(
                          key: const Key('rx_patient_selector_empty'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 40,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 52,
                                height: 52,
                                decoration: BoxDecoration(
                                  color: AppTheme.gsNavy.withValues(alpha: 0.06),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.person_search_outlined,
                                  color: AppTheme.gsNavy,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                allPatients.isEmpty
                                    ? 'No associated patients found'
                                    : 'No matching patients found',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                allPatients.isEmpty
                                    ? 'Patients assigned to your consultations or referrals will appear here.'
                                    : 'Try searching with a different name or mobile number.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Color(0xFF64748B),
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final p = filtered[index];
                            final isSelectable = _isPersistedPatientId(p.id);
                            final isSelected = selectedId.isNotEmpty &&
                                p.id.trim() == selectedId;
                            final phoneLabel = _formatPhone(p.phone);
                            final shortId = _shortPatientId(p.id);
                            final metaParts = <String>[
                              if (p.gender.trim().isNotEmpty) p.gender.trim(),
                              if (p.age.trim().isNotEmpty) '${p.age.trim()} yrs',
                              if (p.city.trim().isNotEmpty) p.city.trim(),
                            ];
                            final itemKeyId = p.id.trim().isNotEmpty
                                ? p.id.trim()
                                : '${index}_${p.name.trim().toLowerCase()}';

                            return InkWell(
                              key: Key('rx_patient_option_$itemKeyId'),
                              onTap: isSelectable
                                  ? () => Navigator.of(context).pop(p)
                                  : null,
                              borderRadius: BorderRadius.circular(14),
                              child: Opacity(
                                opacity: isSelectable ? 1.0 : 0.6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? AppTheme.gsNavy.withValues(alpha: 0.06)
                                        : Colors.white,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: isSelected
                                          ? AppTheme.gsNavy
                                          : const Color(0xFFE2E8F0),
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 20,
                                        backgroundColor: AppTheme.gsNavy
                                            .withValues(alpha: 0.09),
                                        child: Text(
                                          _initials(p.name),
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: AppTheme.gsNavy,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    p.name.trim().isNotEmpty
                                                        ? p.name.trim()
                                                        : 'Patient',
                                                    style: const TextStyle(
                                                      fontSize: 14.5,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Color(0xFF0F172A),
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (shortId.isNotEmpty) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFFF1F5F9),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                    ),
                                                    child: Text(
                                                      'ID: $shortId',
                                                      style: const TextStyle(
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            Color(0xFF475569),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            if (phoneLabel.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Row(
                                                children: [
                                                  const Icon(
                                                    Icons.phone_outlined,
                                                    size: 13,
                                                    color: Color(0xFF64748B),
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Flexible(
                                                    child: Text(
                                                      phoneLabel,
                                                      style: const TextStyle(
                                                        fontSize: 12.5,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                        color:
                                                            Color(0xFF475569),
                                                      ),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                            if (metaParts.isNotEmpty) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                metaParts.join(' · '),
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: Color(0xFF64748B),
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                            if (!isSelectable) ...[
                                              const SizedBox(height: 3),
                                              const Text(
                                                'Unregistered referral patient (account required for E-Rx)',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFFB45309),
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Icon(
                                        isSelected
                                            ? Icons.check_circle_rounded
                                            : (isSelectable
                                                ? Icons.chevron_right_rounded
                                                : Icons.lock_outline_rounded),
                                        size: isSelected ? 22 : 20,
                                        color: isSelected
                                            ? AppTheme.gsNavy
                                            : const Color(0xFF94A3B8),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
