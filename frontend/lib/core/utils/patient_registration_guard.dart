import 'package:flutter/material.dart';
import '../models/user_session.dart';
import '../services/patient_problem_service.dart';
import '../services/session_service.dart';
import '../theme/app_theme.dart';
import '../../features/patient/presentation/screens/patient_profile_completion_screen.dart';

export '../services/patient_problem_service.dart'
    show PatientRegistrationStatus;

/// Centralized, state-machine registration guard for all protected Patient flows.
///
/// Enforces deterministic 4-state verification:
/// - `loading`: Waits for active single-flight profile verification to settle.
/// - `registered`: Proceeds directly to the requested feature.
/// - `incomplete`: Opens [PatientProfileCompletionScreen] and proceeds ONLY
///   after backend-confirmed completion flips status to `registered`.
/// - `error`: Never silently bypasses; displays a Retry dialog until status is
///   verified against backend.
///
/// Guarantees:
/// 1. Existing registered patients (complete profile, legacy non-stub profile,
///    or patient-scoped operational history) are NEVER forced to re-register.
/// 2. Rapid taps, out-of-order profile responses, and cross-account cache bleed
///    can NEVER bypass the guard or stack duplicate registration screens.
class PatientRegistrationGuard {
  const PatientRegistrationGuard._();

  static bool _isGuardBusy = false;

  @visibleForTesting
  static void resetOpenLockForTesting() {
    _isGuardBusy = false;
  }

  /// True when [patient] looks like an auto-created OTP stub account rather
  /// than a real registered profile.
  static bool isAutoCreatedStubProfile(
    PatientProfile patient, {
    UserSession? session,
  }) {
    final name = (patient.name.trim().isNotEmpty
            ? patient.name.trim()
            : (session?.name?.trim() ?? ''))
        .toLowerCase();
    final email = (patient.email.trim().isNotEmpty
            ? patient.email.trim()
            : (session?.email?.trim() ?? ''))
        .toLowerCase();

    final hasGenericName =
        name.isEmpty || name == 'patient' || name.startsWith('user_');
    final hasSyntheticOrEmptyEmail = email.isEmpty ||
        email.endsWith('@dentaguru.internal') ||
        email == 'patient@dentaguru.com' ||
        (email.startsWith('user_') && email.contains('@dentaguru.'));
    final hasCoreProfileDetails = patient.city.trim().isNotEmpty ||
        patient.pincode.trim().isNotEmpty ||
        patient.address.trim().isNotEmpty ||
        patient.age.trim().isNotEmpty ||
        patient.hasValidGender;

    return hasGenericName && hasSyntheticOrEmptyEmail && !hasCoreProfileDetails;
  }

  /// Evaluates strictly patient-scoped operational (non-favourite) history from
  /// [service] so records from another account can never bleed across sessions.
  static bool hasOperationalPatientHistory(
    PatientProblemService service, {
    String? patientId,
  }) {
    return service.hasOwnOperationalPatientHistory(patientId: patientId);
  }

  /// Evaluates favourite doctor/clinic history from [service].
  static bool hasFavouritePatientHistory(PatientProblemService service) {
    return service.myDoctors.isNotEmpty || service.myFavouriteClinics.isNotEmpty;
  }

  /// Synchronous evaluation for guards that already hold verified state
  /// (e.g. unit assertions or synchronous UI hints). Never treats `loading` or
  /// `error` as `registered`.
  static bool isRegisteredPatient({
    required PatientProfile patient,
    required UserSession? session,
    required bool hasOperationalHistory,
    bool hasFavouriteHistory = false,
    PatientRegistrationStatus? verifiedStatus,
  }) {
    if (verifiedStatus == PatientRegistrationStatus.error ||
        verifiedStatus == PatientRegistrationStatus.loading) {
      return false;
    }

    final meta = session?.metadata ?? const <String, dynamic>{};
    final explicitlyCompleted = meta['profileCompleted'] == true;
    final explicitlyNewOrPending =
        meta['isNewPatient'] == true || meta['requiresProfileCompletion'] == true;

    // 1. Confirmed completion always allows access.
    if (explicitlyCompleted) return true;

    // 2. Existing patient-scoped operational records belong strictly to
    //    already-registered patients.
    if (hasOperationalHistory) return true;

    // 3. Explicit new/incomplete OTP patient must complete registration before
    //    using protected features (favourites alone never bypass this).
    if (explicitlyNewOrPending ||
        verifiedStatus == PatientRegistrationStatus.incomplete) {
      return false;
    }

    // 4. Required profile fields satisfied.
    if (patient.isProfileComplete) return true;

    // 5. Legacy / existing real accounts (non-stub profiles with real name/email
    //    or saved favourites, even if an optional/legacy field like gender is
    //    missing) must never be treated as brand-new patients.
    final isStub = isAutoCreatedStubProfile(patient, session: session);
    if (!isStub || hasFavouriteHistory) {
      return true;
    }

    // 6. Auto-created incomplete stub with no operational history -> must register.
    return false;
  }

  /// Resolves the authoritative 4-state [PatientRegistrationStatus] for the
  /// active patient, awaiting any in-flight verification when status is
  /// `loading` (or belongs to another user).
  static Future<PatientRegistrationStatus> resolveVerifiedStatus({
    required PatientProblemService patientService,
    bool forceRefresh = false,
    bool? hasOperationalHistoryOverride,
    bool? hasFavouriteHistoryOverride,
  }) async {
    final session = SessionService().currentSession;
    final activeUid = (session?.canonicalUserId.trim().isNotEmpty == true
        ? session!.canonicalUserId.trim()
        : (session?.userId.trim().isNotEmpty == true
            ? session!.userId.trim()
            : patientService.currentPatient.id.trim()));

    final hasOpHistory = hasOperationalHistoryOverride ??
        hasOperationalPatientHistory(patientService, patientId: activeUid);
    final hasFavHistory = hasFavouriteHistoryOverride ??
        hasFavouritePatientHistory(patientService);

    // If no active patient session exists (e.g., isolated widget tests),
    // evaluate deterministically from the mounted PatientProfile + history.
    if (session == null || session.role.trim().toLowerCase() != 'patient') {
      final registered = isRegisteredPatient(
        patient: patientService.currentPatient,
        session: session,
        hasOperationalHistory: hasOpHistory,
        hasFavouriteHistory: hasFavHistory,
      );
      return registered
          ? PatientRegistrationStatus.registered
          : PatientRegistrationStatus.incomplete;
    }

    // If a previous verification failed with an error, re-verify when forced,
    // or return `error` so the caller presents a Retry flow instead of bypassing.
    if (!forceRefresh &&
        patientService.patientRegistrationUserId == activeUid &&
        patientService.patientRegistrationStatus ==
            PatientRegistrationStatus.error &&
        !patientService.isVerifyingPatientRegistration) {
      return PatientRegistrationStatus.error;
    }

    // Wait for any in-flight verification ONLY when status is still `loading`,
    // belongs to a different user, or an explicit `forceRefresh` was requested.
    // Once status is decisively `registered` or `incomplete` for the active user,
    // never stall UI navigation on a background profile refresh.
    final bool hasDecisiveStatusForUser =
        patientService.patientRegistrationUserId == activeUid &&
            (patientService.patientRegistrationStatus ==
                    PatientRegistrationStatus.registered ||
                patientService.patientRegistrationStatus ==
                    PatientRegistrationStatus.incomplete);

    if (forceRefresh || !hasDecisiveStatusForUser) {
      final verified = await patientService.ensurePatientRegistrationVerified(
        forceRefresh: forceRefresh,
      );
      if (verified == PatientRegistrationStatus.error) {
        return PatientRegistrationStatus.error;
      }
      if (verified == PatientRegistrationStatus.incomplete) {
        // Still allow if patient-scoped operational history was synced concurrently
        final latestOp = hasOperationalHistoryOverride ??
            hasOperationalPatientHistory(patientService, patientId: activeUid);
        return latestOp
            ? PatientRegistrationStatus.registered
            : PatientRegistrationStatus.incomplete;
      }
      if (verified == PatientRegistrationStatus.registered) {
        return PatientRegistrationStatus.registered;
      }
    }

    final currentStatus = patientService.patientRegistrationUserId == activeUid
        ? patientService.patientRegistrationStatus
        : PatientRegistrationStatus.loading;

    if (currentStatus == PatientRegistrationStatus.error) {
      return PatientRegistrationStatus.error;
    }
    if (currentStatus == PatientRegistrationStatus.loading) {
      return PatientRegistrationStatus.error;
    }

    final latestSession = SessionService().currentSession;
    final latestOp = hasOperationalHistoryOverride ??
        hasOperationalPatientHistory(patientService, patientId: activeUid);
    final latestFav = hasFavouriteHistoryOverride ??
        hasFavouritePatientHistory(patientService);

    final registered = isRegisteredPatient(
      patient: patientService.currentPatient,
      session: latestSession,
      hasOperationalHistory: latestOp,
      hasFavouriteHistory: latestFav,
      verifiedStatus: currentStatus,
    );
    return registered
        ? PatientRegistrationStatus.registered
        : PatientRegistrationStatus.incomplete;
  }

  /// Displays a clear Retry dialog when registration status could not be
  /// verified because of an API/network failure. Returns `true` if the user
  /// chose to retry, `false` otherwise.
  static Future<bool> _showVerificationErrorDialog(
    BuildContext context, {
    required String errorMessage,
  }) async {
    if (!context.mounted) return false;
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => AlertDialog(
        key: const Key('patient_registration_verify_error_dialog'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.cloud_off_rounded, color: AppTheme.gsRed, size: 22),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Verification Required',
                style: TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.gsNavy,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          errorMessage.trim().isNotEmpty
              ? errorMessage.trim()
              : 'Unable to verify your patient registration status right now. Please check your connection and retry.',
          style: const TextStyle(
            fontSize: 13.5,
            color: Color(0xFF475569),
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            key: const Key('patient_registration_error_cancel_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(
              'Cancel',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
              ),
            ),
          ),
          ElevatedButton(
            key: const Key('patient_registration_retry_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsNavy,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Retry',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
    return retry == true;
  }

  /// Common async guard for every protected Patient Dashboard feature.
  ///
  /// Acquires a single re-entry lock immediately (preventing rapid-tap races
  /// while profile verification is in flight), waits for `loading` status to
  /// settle, shows Retry on `error` (never bypassing), and opens
  /// [PatientProfileCompletionScreen] on `incomplete`.
  static Future<bool> guardAction(
    BuildContext context, {
    required PatientProblemService patientService,
    required String serviceTitle,
    required VoidCallback onAllowed,
    bool? hasOperationalHistoryOverride,
    bool? hasFavouriteHistoryOverride,
    VoidCallback? onAfterCompleted,
  }) async {
    // Acquire re-entry lock BEFORE any async gap so rapid taps on multiple
    // buttons/tabs while loading or registering can NEVER race or stack.
    if (_isGuardBusy) return false;
    _isGuardBusy = true;
    try {
      bool forceNextCheck = false;
      while (true) {
        final status = await resolveVerifiedStatus(
          patientService: patientService,
          forceRefresh: forceNextCheck,
          hasOperationalHistoryOverride: hasOperationalHistoryOverride,
          hasFavouriteHistoryOverride: hasFavouriteHistoryOverride,
        );
        forceNextCheck = false;
        if (!context.mounted) return false;

        if (status == PatientRegistrationStatus.registered) {
          onAllowed();
          return true;
        }

        if (status == PatientRegistrationStatus.error) {
          final shouldRetry = await _showVerificationErrorDialog(
            context,
            errorMessage: patientService.patientRegistrationError ??
                'Unable to verify your patient registration status. Please retry.',
          );
          if (!context.mounted || !shouldRetry) return false;
          forceNextCheck = true;
          continue;
        }

        // status == PatientRegistrationStatus.incomplete
        final completed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => PatientProfileCompletionScreen(
              serviceTitle: serviceTitle,
            ),
          ),
        );
        if (!context.mounted || completed != true) return false;

        final postStatus = await resolveVerifiedStatus(
          patientService: patientService,
          hasOperationalHistoryOverride: hasOperationalHistoryOverride,
          hasFavouriteHistoryOverride: hasFavouriteHistoryOverride,
        );
        if (!context.mounted) return false;

        if (postStatus == PatientRegistrationStatus.registered) {
          onAfterCompleted?.call();
          onAllowed();
          return true;
        }
        return false;
      }
    } finally {
      _isGuardBusy = false;
    }
  }
}
