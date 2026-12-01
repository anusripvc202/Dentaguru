import 'package:flutter/material.dart';

import '../../../../core/models/medical_specialty_model.dart';
import '../../../../core/theme/app_theme.dart';

/// Reusable, responsive, searchable A–Z multi-select department selector
/// shared by **Clinic Registration** and **Edit Clinic Details**.
///
/// Guarantees:
/// - Automatically sorts all masterdata departments in ascending alphabetical order (A–Z, case-insensitive).
/// - Never duplicates, removes, or renames existing masterdata departments.
/// - Newly added departments in masterdata automatically appear in their exact alphabetical position.
/// - Supports multi-selection, deselection via checkbox rows or removable chips, and real-time search.
/// - Shows a clear empty-state message when no department matches the search query.
class ClinicDepartmentSelector extends StatefulWidget {
  final List<MedicalSpecialtyModel> allDepartments;
  final List<String> selectedDepartmentIds;
  final List<String> selectedDepartmentNames;
  final void Function(List<String> ids, List<String> names) onSelectionChanged;
  final bool enabled;
  final String keyPrefix;
  final String? helperText;
  final double listMaxHeight;

  const ClinicDepartmentSelector({
    super.key,
    required this.allDepartments,
    this.selectedDepartmentIds = const [],
    this.selectedDepartmentNames = const [],
    required this.onSelectionChanged,
    this.enabled = true,
    this.keyPrefix = 'clinic',
    this.helperText,
    this.listMaxHeight = 220,
  });

  /// Returns a deduplicated, strictly A–Z case-insensitively sorted list of departments.
  static List<MedicalSpecialtyModel> sortDepartmentsAlphabetically(
    Iterable<MedicalSpecialtyModel> raw,
  ) {
    final seenNames = <String>{};
    final deduped = <MedicalSpecialtyModel>[];
    for (final dept in raw) {
      final cleanName = dept.name.trim();
      final key = cleanName.toLowerCase();
      if (cleanName.isEmpty || seenNames.contains(key)) continue;
      seenNames.add(key);
      deduped.add(dept);
    }
    deduped.sort(
      (a, b) => a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase()),
    );
    return deduped;
  }

  /// Resolves mixed selected IDs and legacy department names against the sorted masterdata.
  static ({List<String> ids, List<String> names}) normalizeSelection({
    required List<MedicalSpecialtyModel> masterDepartments,
    Iterable<String> selectedIds = const [],
    Iterable<String> selectedNames = const [],
  }) {
    final sorted = sortDepartmentsAlphabetically(masterDepartments);
    final selectedIdSet = selectedIds
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final selectedNameSet = selectedNames
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();

    final ids = <String>[];
    final names = <String>[];
    final matchedNamesLower = <String>{};

    for (final dept in sorted) {
      final idLower = dept.id.trim().toLowerCase();
      final codeLower = dept.code.trim().toLowerCase();
      final nameLower = dept.name.trim().toLowerCase();
      final isSelected = selectedIdSet.contains(idLower) ||
          selectedIdSet.contains(codeLower) ||
          selectedNameSet.contains(nameLower);
      if (isSelected) {
        ids.add(dept.id);
        names.add(dept.name.trim());
        matchedNamesLower.add(nameLower);
      }
    }

    // Preserve any legacy department names that were previously saved on the clinic
    for (final rawName in selectedNames) {
      final clean = rawName.trim();
      final lower = clean.toLowerCase();
      if (clean.isNotEmpty && !matchedNamesLower.contains(lower)) {
        matchedNamesLower.add(lower);
        names.add(clean);
      }
    }

    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return (ids: ids, names: names);
  }

  @override
  State<ClinicDepartmentSelector> createState() => _ClinicDepartmentSelectorState();
}

class _ClinicDepartmentSelectorState extends State<ClinicDepartmentSelector> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isDeptSelected(
    MedicalSpecialtyModel dept,
    Set<String> idSetLower,
    Set<String> nameSetLower,
  ) {
    final idLower = dept.id.trim().toLowerCase();
    final codeLower = dept.code.trim().toLowerCase();
    final nameLower = dept.name.trim().toLowerCase();
    return idSetLower.contains(idLower) ||
        idSetLower.contains(codeLower) ||
        nameSetLower.contains(nameLower);
  }

  void _toggleDepartment(
    MedicalSpecialtyModel target,
    List<MedicalSpecialtyModel> sortedMaster,
  ) {
    if (!widget.enabled) return;
    final current = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: sortedMaster,
      selectedIds: widget.selectedDepartmentIds,
      selectedNames: widget.selectedDepartmentNames,
    );

    final nextIds = current.ids.toSet();
    final nextNames = current.names.toSet();
    final targetIdLower = target.id.trim().toLowerCase();
    final targetNameLower = target.name.trim().toLowerCase();

    final alreadySelected = nextIds.any((e) => e.toLowerCase() == targetIdLower) ||
        nextNames.any((e) => e.toLowerCase() == targetNameLower);

    if (alreadySelected) {
      nextIds.removeWhere((e) => e.toLowerCase() == targetIdLower);
      nextNames.removeWhere((e) => e.toLowerCase() == targetNameLower);
    } else {
      nextIds.add(target.id);
      nextNames.add(target.name.trim());
    }

    final normalized = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: sortedMaster,
      selectedIds: nextIds,
      selectedNames: nextNames,
    );
    widget.onSelectionChanged(normalized.ids, normalized.names);
  }

  void _removeByName(
    String nameToRemove,
    List<MedicalSpecialtyModel> sortedMaster,
  ) {
    if (!widget.enabled) return;
    final current = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: sortedMaster,
      selectedIds: widget.selectedDepartmentIds,
      selectedNames: widget.selectedDepartmentNames,
    );
    final lowerTarget = nameToRemove.trim().toLowerCase();
    final matchingMaster = sortedMaster
        .where((d) => d.name.trim().toLowerCase() == lowerTarget)
        .map((d) => d.id.trim().toLowerCase())
        .toSet();

    final nextIds = current.ids
        .where((id) => !matchingMaster.contains(id.trim().toLowerCase()))
        .toList();
    final nextNames = current.names
        .where((n) => n.trim().toLowerCase() != lowerTarget)
        .toList();

    final normalized = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: sortedMaster,
      selectedIds: nextIds,
      selectedNames: nextNames,
    );
    widget.onSelectionChanged(normalized.ids, normalized.names);
  }

  @override
  Widget build(BuildContext context) {
    final sortedAll = ClinicDepartmentSelector.sortDepartmentsAlphabetically(
      widget.allDepartments,
    );
    final normalized = ClinicDepartmentSelector.normalizeSelection(
      masterDepartments: sortedAll,
      selectedIds: widget.selectedDepartmentIds,
      selectedNames: widget.selectedDepartmentNames,
    );
    final idSetLower = normalized.ids.map((e) => e.trim().toLowerCase()).toSet();
    final nameSetLower = normalized.names.map((e) => e.trim().toLowerCase()).toSet();

    final query = _searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? sortedAll
        : sortedAll
            .where((d) => d.name.trim().toLowerCase().contains(query))
            .toList();

    return Column(
      key: Key('${widget.keyPrefix}_department_selector'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Select Departments',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (normalized.names.isNotEmpty)
              Container(
                key: Key('${widget.keyPrefix}_dept_selected_count'),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${normalized.names.length} selected',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy,
                  ),
                ),
              ),
          ],
        ),
        if (widget.helperText != null && widget.helperText!.trim().isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(
            widget.helperText!,
            style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
          ),
        ],
        if (normalized.names.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            key: Key('${widget.keyPrefix}_selected_dept_chips'),
            spacing: 6,
            runSpacing: 6,
            children: normalized.names.map((name) {
              return InputChip(
                key: Key('${widget.keyPrefix}_selected_chip_$name'),
                label: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.gsNavy,
                  ),
                ),
                backgroundColor: AppTheme.gsNavy.withValues(alpha: 0.08),
                deleteIcon: const Icon(Icons.close_rounded, size: 15, color: AppTheme.gsNavy),
                onDeleted: widget.enabled ? () => _removeByName(name, sortedAll) : null,
                side: BorderSide(color: AppTheme.gsNavy.withValues(alpha: 0.25)),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              );
            }).toList(),
          ),
        ],
        const SizedBox(height: 8),
        TextField(
          key: Key('${widget.keyPrefix}_dept_search_input'),
          controller: _searchCtrl,
          enabled: widget.enabled,
          onChanged: (val) => setState(() => _searchQuery = val),
          decoration: InputDecoration(
            hintText: 'Search departments (A–Z)...',
            hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
            prefixIcon: const Icon(Icons.search_rounded, size: 19, color: AppTheme.gsNavy),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    key: Key('${widget.keyPrefix}_dept_search_clear'),
                    icon: const Icon(Icons.close_rounded, size: 17),
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
            isDense: true,
            filled: true,
            fillColor: const Color(0xFFF8FAFC),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppTheme.gsNavy, width: 1.4),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: filtered.isEmpty
              ? Padding(
                  key: Key('${widget.keyPrefix}_dept_empty_state'),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
                  child: Row(
                    children: [
                      const Icon(Icons.search_off_rounded, size: 18, color: Color(0xFF94A3B8)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _searchQuery.trim().isNotEmpty
                              ? 'No matching department found for "${_searchQuery.trim()}".'
                              : 'No departments available.',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF64748B),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: widget.listMaxHeight),
                  child: ListView.separated(
                    key: Key('${widget.keyPrefix}_dept_list'),
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Divider(
                      height: 1,
                      color: Color(0xFFF1F5F9),
                    ),
                    itemBuilder: (_, idx) {
                      final dept = filtered[idx];
                      final isSelected = _isDeptSelected(dept, idSetLower, nameSetLower);
                      return InkWell(
                        key: Key('${widget.keyPrefix}_dept_option_${dept.id}'),
                        onTap: widget.enabled
                            ? () => _toggleDepartment(dept, sortedAll)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 22,
                                height: 22,
                                child: Checkbox(
                                  value: isSelected,
                                  onChanged: widget.enabled
                                      ? (_) => _toggleDepartment(dept, sortedAll)
                                      : null,
                                  activeColor: AppTheme.gsNavy,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  dept.name.trim(),
                                  key: Key('${widget.keyPrefix}_dept_name_$idx'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                    color: isSelected
                                        ? AppTheme.gsNavy
                                        : const Color(0xFF1E293B),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
