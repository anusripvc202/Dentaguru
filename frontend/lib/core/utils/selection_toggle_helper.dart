/// Shared single-selection toggle logic for doctor, clinic, and patient cards.
class SelectionToggleHelper {
  const SelectionToggleHelper._();

  /// Returns `true` when [candidate] matches [current] by [idOf]
  /// (falling back to equality only when both IDs are empty).
  static bool isSameSelection<T>({
    required T? current,
    required T candidate,
    required String Function(T item) idOf,
  }) {
    if (current == null) return false;
    final currentId = idOf(current).trim();
    final candidateId = idOf(candidate).trim();
    if (currentId.isNotEmpty && candidateId.isNotEmpty) {
      return currentId == candidateId;
    }
    return current == candidate;
  }

  /// Toggles single selection:
  /// - If [tapped] matches [current] by [idOf], returns `null` (deselect).
  /// - Otherwise returns [tapped] (select or switch selection).
  static T? toggleSingle<T>({
    required T? current,
    required T tapped,
    required String Function(T item) idOf,
  }) {
    if (isSameSelection(current: current, candidate: tapped, idOf: idOf)) {
      return null;
    }
    return tapped;
  }
}
