import 'package:supabase_flutter/supabase_flutter.dart';

/// Builds strict, role-scoped Supabase Realtime filter configurations (H-2 & L-1).
class RealtimeFilterHelper {
  RealtimeFilterHelper._();

  static final RegExp _uuidRegex = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  static bool isValidUuid(String? value) {
    if (value == null) return false;
    return _uuidRegex.hasMatch(value.trim());
  }

  /// Resolves all authorized `notifications.recipient_id` targets for a Doctor:
  /// - `dentists.id` (entity ID)
  /// - `users.id` (session user ID)
  /// - `'ALL'` (global broadcast)
  static List<String> buildDoctorNotificationRecipients({
    String? dentistId,
    String? userId,
  }) {
    final ids = <String>{};
    final d = (dentistId ?? '').trim();
    final u = (userId ?? '').trim();
    if (d.isNotEmpty) ids.add(d);
    if (u.isNotEmpty) ids.add(u);
    ids.add('ALL');
    return ids.toList(growable: false);
  }

  /// Resolves all authorized `notifications.recipient_id` targets for a Clinic:
  /// - `clinics.id` (entity ID)
  /// - `users.id` (session user ID)
  /// - `'ALL'` and `'ALL_CLINICS'` (broadcasts)
  static List<String> buildClinicNotificationRecipients({
    String? clinicId,
    String? userId,
  }) {
    final ids = <String>{};
    final c = (clinicId ?? '').trim();
    final u = (userId ?? '').trim();
    if (c.isNotEmpty) ids.add(c);
    if (u.isNotEmpty) ids.add(u);
    ids.add('ALL');
    ids.add('ALL_CLINICS');
    return ids.toList(growable: false);
  }

  /// Creates a `PostgresChangeFilter` using `inFilter` on `recipient_id`
  /// when 2+ targets exist, or `eq` when 1 target exists.
  static PostgresChangeFilter? buildRecipientIdFilter(List<String> recipientIds) {
    final clean = recipientIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (clean.isEmpty) return null;
    if (clean.length == 1) {
      return PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'recipient_id',
        value: clean.first,
      );
    }
    return PostgresChangeFilter(
      type: PostgresChangeFilterType.inFilter,
      column: 'recipient_id',
      value: clean,
    );
  }
}
