import 'dart:async';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/api_constants.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/patient_problem_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/denta_guru_logo.dart';
import '../../admin_web_router.dart';
import '../../admin_web_session_guard.dart';

/// GS HEALTH — Dedicated Laptop/Desktop Admin Web Login Screen (Mobile OTP Only)
///
/// Reuses existing Express Admin OTP APIs (`ApiService.requestOtp` / `verifyOtp`)
/// and `SessionService` while strictly blocking non-Admin roles (Patient, Doctor, Clinic).
class AdminWebLoginScreen extends StatefulWidget {
  final bool accessDeniedNotice;
  final bool sessionExpiredNotice;
  final bool? requireRuntimeStagingOtpKey;
  final int resendCooldownDurationSeconds;
  final void Function(String route)? onAuthenticatedNavigate;

  const AdminWebLoginScreen({
    super.key,
    this.accessDeniedNotice = false,
    this.sessionExpiredNotice = false,
    this.requireRuntimeStagingOtpKey,
    this.resendCooldownDurationSeconds = 30,
    this.onAuthenticatedNavigate,
  });

  @override
  State<AdminWebLoginScreen> createState() => _AdminWebLoginScreenState();
}

class _AdminWebLoginScreenState extends State<AdminWebLoginScreen> {
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();

  /// Memory-only Staging QA Access Key controller.
  /// NEVER persisted to SharedPreferences, FlutterSecureStorage, localStorage,
  /// sessionStorage, or logs; cleared immediately on verification, cancel, or dispose.
  final TextEditingController _stagingQaKeyController = TextEditingController();
  bool _obscureStagingQaKey = true;
  bool _runtimeKeyPromptRequired = false;

  bool _otpSent = false;
  bool _isBusy = false;
  bool _isCooldownError = false;
  int _resendCooldownSeconds = 0;
  Timer? _resendTimer;
  String? _errorMessage;
  String? _infoMessage;
  String? _devOtpBanner;

  bool get _shouldShowStagingQaKeyField {
    if (widget.requireRuntimeStagingOtpKey != null) {
      return widget.requireRuntimeStagingOtpKey! || _runtimeKeyPromptRequired;
    }
    return _runtimeKeyPromptRequired;
  }

  void _clearStagingQaKeyFromMemory() {
    _stagingQaKeyController.clear();
  }

  void _handleCancelOtpFlow() {
    _resendTimer?.cancel();
    _otpController.clear();
    _clearStagingQaKeyFromMemory();
    setState(() {
      _otpSent = false;
      _runtimeKeyPromptRequired = false;
      _isCooldownError = false;
      _resendCooldownSeconds = 0;
      _devOtpBanner = null;
      _infoMessage = null;
      _errorMessage = null;
    });
  }

  @override
  void initState() {
    super.initState();
    final expiredGuardMsg = AdminWebSessionGuard().sessionExpiredNotice.value;
    if (widget.accessDeniedNotice) {
      _errorMessage =
          'Access Denied: Only authorized GS Health Admin or Sub-Admin accounts can access this web console. Please use the GS Health mobile app.';
    } else if (widget.sessionExpiredNotice ||
        (expiredGuardMsg != null && expiredGuardMsg.trim().isNotEmpty)) {
      _errorMessage = (expiredGuardMsg != null && expiredGuardMsg.trim().isNotEmpty)
          ? expiredGuardMsg
          : 'Your administrator session has expired or is no longer valid. Please sign in again with your registered mobile number and OTP.';
      AdminWebSessionGuard().acknowledgeSessionExpired();
    }
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _clearStagingQaKeyFromMemory();
    _stagingQaKeyController.dispose();
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startResendCooldown(int seconds) {
    _resendTimer?.cancel();
    if (seconds <= 0) {
      setState(() {
        _resendCooldownSeconds = 0;
        if (_isCooldownError) {
          _errorMessage = null;
          _isCooldownError = false;
        }
      });
      return;
    }
    setState(() => _resendCooldownSeconds = seconds);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldownSeconds <= 1) {
        timer.cancel();
        setState(() {
          _resendCooldownSeconds = 0;
          if (_isCooldownError) {
            _errorMessage = null;
            _isCooldownError = false;
          }
        });
      } else {
        setState(() => _resendCooldownSeconds--);
      }
    });
  }

  int _extractWaitSeconds(Map<String, dynamic> res, String msg) {
    final retryAfter = res['retryAfterSeconds'] ?? res['cooldownSeconds'] ?? res['waitSeconds'];
    if (retryAfter is num && retryAfter > 0) return retryAfter.ceil();
    final match = RegExp(r'wait\s+(\d+)\s+second', caseSensitive: false).firstMatch(msg);
    if (match != null) {
      final parsed = int.tryParse(match.group(1) ?? '');
      if (parsed != null && parsed > 0) return parsed;
    }
    return 0;
  }

  String _normalizedPhone() {
    final digits = _phoneController.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 10) return '+91$digits';
    if (digits.length == 12 && digits.startsWith('91')) return '+$digits';
    return _phoneController.text.trim();
  }

  Future<void> _handleSendOtp({bool isResend = false}) async {
    if (_isBusy) return;
    if (isResend && _resendCooldownSeconds > 0) return;

    final cleanPhone = _normalizedPhone();
    final digits = cleanPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length < 10) {
      setState(() {
        _isCooldownError = false;
        _errorMessage = 'Enter a valid registered Admin 10-digit mobile number.';
        _infoMessage = null;
      });
      return;
    }

    final runtimeQaKey = _stagingQaKeyController.text.trim();
    if (_shouldShowStagingQaKeyField && runtimeQaKey.isEmpty) {
      setState(() {
        _isCooldownError = false;
        _errorMessage = 'Enter the Staging QA Access Key to request an Admin Web verification code.';
        _infoMessage = null;
      });
      return;
    }

    final wasQaKeyFieldVisible = _shouldShowStagingQaKeyField;

    setState(() {
      _isBusy = true;
      _isCooldownError = false;
      _errorMessage = null;
      _infoMessage = null;
      if (!isResend) _devOtpBanner = null;
    });

    try {
      final res = await ApiService().requestOtp(
        phone: cleanPhone,
        stagingOtpKeyOverride: runtimeQaKey.isNotEmpty ? runtimeQaKey : null,
        clientPortal: 'admin_web',
      );
      if (!mounted) return;

      if (res['success'] == true) {
        final devCode = ApiConstants.allowOnScreenOtpDisplay
            ? (res['devOtp'] ?? res['otp'] ?? '').toString().trim()
            : '';
        final waitSec = _extractWaitSeconds(res, '');
        setState(() {
          _otpSent = true;
          _isCooldownError = false;
          _infoMessage = isResend
              ? 'A new verification code has been sent to $cleanPhone.'
              : 'Verification code dispatched to $cleanPhone.';
          _devOtpBanner = devCode.isNotEmpty ? devCode : _devOtpBanner;
        });
        _startResendCooldown(waitSec > 0 ? waitSec : widget.resendCooldownDurationSeconds);
      } else {
        final errCode = (res['code'] ?? '').toString().trim().toUpperCase();
        final errMsg = (res['message'] ?? 'Unable to send verification code. Please try again.').toString();
        final serverWait = _extractWaitSeconds(res, errMsg);
        setState(() {
          if (errCode == 'STAGING_OTP_KEY_REQUIRED') {
            _runtimeKeyPromptRequired = true;
            _isCooldownError = false;
            if (!wasQaKeyFieldVisible && runtimeQaKey.isEmpty) {
              _infoMessage = 'Enter the Staging QA Access Key to request an Admin Web verification code.';
              _errorMessage = null;
            } else {
              _errorMessage = errMsg;
            }
          } else {
            _isCooldownError = serverWait > 0;
            _errorMessage = errMsg;
          }
        });
        if (serverWait > 0) {
          _startResendCooldown(serverWait);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isCooldownError = false;
        _errorMessage = 'Failed to request OTP: $e';
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleVerifyOtpAndSignIn() async {
    if (_isBusy) return;
    final cleanPhone = _normalizedPhone();
    final code = _otpController.text.trim();
    if (code.length < 4) {
      setState(() => _errorMessage = 'Enter the verification code sent to your mobile.');
      return;
    }

    setState(() {
      _isBusy = true;
      _errorMessage = null;
      _infoMessage = null;
    });

    try {
      final res = await ApiService().verifyOtp(
        phone: cleanPhone,
        code: code,
        role: 'Admin',
        autoCreatePatient: false,
      );
      if (!mounted) return;

      if (res['success'] != true) {
        setState(() {
          _errorMessage = (res['message'] ?? 'Invalid or expired verification code.').toString();
        });
        return;
      }

      await _completeAdminSessionFromPayload(res, fallbackPhone: cleanPhone);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'OTP verification failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _completeAdminSessionFromPayload(
    Map<String, dynamic> res, {
    String fallbackPhone = '',
  }) async {
    final rawUser = res['user'] is Map
        ? Map<String, dynamic>.from(res['user'] as Map)
        : <String, dynamic>{};
    final rawRole = (rawUser['role'] ?? res['role'] ?? '').toString().trim();
    final isSubAdmin = isSubAdminRole(rawRole) || res['isSubAdmin'] == true;
    final isMainAdmin = isMainAdminRole(rawRole) || (res['isAdmin'] == true && !isSubAdmin);

    // STRICT ROLE ENFORCEMENT: Reject Patient, Doctor, Clinic accounts immediately
    if (!isMainAdmin && !isSubAdmin) {
      _clearStagingQaKeyFromMemory();
      if (SessionService().currentSession != null) {
        await SessionService().clearSession(notifyBackend: false);
      }
      if (!mounted) return;
      setState(() {
        _runtimeKeyPromptRequired = false;
        _isCooldownError = false;
        _errorMessage =
            'Access Denied: This web dashboard is restricted to authorized GS Health Admin and Sub-Admin accounts. Patients, Doctors, and Clinics should sign in using the GS Health mobile app.';
      });
      return;
    }

    final statusUpper = (rawUser['status'] ?? 'ACTIVE').toString().trim().toUpperCase();
    if (statusUpper == 'INACTIVE' ||
        statusUpper == 'DEACTIVATED' ||
        statusUpper == 'SUSPENDED' ||
        statusUpper == 'BLOCKED') {
      _clearStagingQaKeyFromMemory();
      if (SessionService().currentSession != null) {
        await SessionService().clearSession(notifyBackend: false);
      }
      if (!mounted) return;
      setState(() {
        _runtimeKeyPromptRequired = false;
        _isCooldownError = false;
        _errorMessage = 'Access Denied: Your administrator account has been deactivated.';
      });
      return;
    }

    final token = (res['token'] ?? res['accessToken'] ?? '').toString().trim();
    final userId = (rawUser['id'] ?? res['userId'] ?? '').toString().trim();
    if (token.isEmpty || userId.isEmpty) {
      setState(() {
        _errorMessage = 'Authentication succeeded without a valid session token. Please try again.';
      });
      return;
    }

    final userName = (rawUser['name'] ?? (isSubAdmin ? 'Coordinator' : 'Main Admin')).toString().trim();
    final userEmail = (rawUser['email'] ?? '').toString().trim();
    final userPhone = (rawUser['phone'] ?? fallbackPhone).toString().trim();
    final refreshToken = (res['refreshToken'] ?? '').toString().trim();
    final sessionId = (res['sessionId'] ?? '').toString().trim();
    final realtimeToken = (res['realtimeToken'] ?? '').toString().trim();
    final realtimeExpRaw = (res['realtimeTokenExpiresAt'] ?? '').toString().trim();
    final realtimeExp = realtimeExpRaw.isNotEmpty ? DateTime.tryParse(realtimeExpRaw) : null;

    if (isSubAdmin) {
      final perms = rawUser['permissions'] is List
          ? List<String>.from((rawUser['permissions'] as List).map((e) => e.toString()))
          : <String>[];
      final districts = rawUser['assignedDistricts'] is List
          ? List<dynamic>.from(rawUser['assignedDistricts'] as List)
          : (rawUser['districts'] is List ? List<dynamic>.from(rawUser['districts'] as List) : null);
      PatientProblemService().setSubAdminSession(
        id: userId,
        name: userName,
        email: userEmail,
        phone: userPhone,
        permissions: perms,
        assignedDistricts: districts,
        status: statusUpper,
      );
    } else {
      PatientProblemService().clearSubAdminSession();
      PatientProblemService().setAdminMode(true);
    }

    await SessionService().saveSession(
      token: token,
      refreshToken: refreshToken.isNotEmpty ? refreshToken : null,
      sessionId: sessionId.isNotEmpty ? sessionId : null,
      role: isSubAdmin ? 'Sub-Admin' : 'ADMIN',
      userId: userId,
      email: userEmail,
      phone: userPhone,
      name: userName,
      realtimeToken: realtimeToken.isNotEmpty ? realtimeToken : null,
      realtimeTokenExpiresAt: realtimeExp,
      metadata: {
        ...rawUser,
        'accountUserId': userId,
        'isSubAdmin': isSubAdmin,
        'portal': 'admin_web',
      },
    );
    AdminWebSessionGuard().onFreshAdminLogin(token: token);
    _clearStagingQaKeyFromMemory();
    _runtimeKeyPromptRequired = false;
    _otpController.clear();

    final targetRoute = isSubAdmin ? '/sub-admin' : '/admin';
    if (!mounted) return;
    if (widget.onAuthenticatedNavigate != null) {
      widget.onAuthenticatedNavigate!(targetRoute);
      return;
    }
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go(targetRoute);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF1F5F9),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 920;
          if (isWide) {
            return Row(
              children: [
                Expanded(
                  flex: 5,
                  child: _buildBrandHeroPanel(),
                ),
                Expanded(
                  flex: 6,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: _buildSignInCard(),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          // Tablet / compact desktop layout (e.g., 768x1024)
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const DentaGuruLogo(height: 54),
                    const SizedBox(height: 10),
                    const Text(
                      'GS HEALTH — Admin Web Console',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                    ),
                    const SizedBox(height: 18),
                    _buildSignInCard(),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBrandHeroPanel() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppTheme.gsNavy, Color(0xFF0A3A78), Color(0xFF0E2954)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, heroConstraints) {
          final isCompactHeight = heroConstraints.maxHeight < 740;
          final verticalPad = isCompactHeight ? 24.0 : 38.0;
          final horizontalPad = heroConstraints.maxWidth < 520 ? 28.0 : 44.0;
          final headingSize = isCompactHeight ? 24.0 : 28.0;
          final featureGap = isCompactHeight ? 8.0 : 12.0;
          final sectionGap = isCompactHeight ? 18.0 : 28.0;

          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: horizontalPad, vertical: verticalPad),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (heroConstraints.maxHeight - verticalPad * 2).clamp(0.0, double.infinity),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: DentaGuruLogo(height: isCompactHeight ? 36 : 42),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ADMIN WEB PORTAL',
                              style: TextStyle(
                                fontSize: 11,
                                letterSpacing: 1.4,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF93C5FD),
                              ),
                            ),
                            Text(
                              'GS Health Operations',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: sectionGap),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Desktop Clinical Administration & Reporting Console',
                        style: TextStyle(
                          fontSize: headingSize,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Manage patients, verified doctors, partner clinics, referrals, daily activity calendars, and complete data exports from one unified desktop workspace.',
                        style: TextStyle(
                          fontSize: isCompactHeight ? 13.0 : 14.0,
                          height: 1.5,
                          color: const Color(0xFFCBD5E1),
                        ),
                      ),
                      SizedBox(height: isCompactHeight ? 16 : 24),
                      _heroFeatureRow(Icons.event_available_rounded, 'Activity Calendar — Daily Quick Review'),
                      SizedBox(height: featureGap),
                      _heroFeatureRow(Icons.download_for_offline_rounded, 'Complete Data Export (.xlsx, .csv, .pdf)'),
                      SizedBox(height: featureGap),
                      _heroFeatureRow(Icons.verified_user_rounded, 'Doctor, Clinic & Sub-Admin RBAC Governance'),
                      SizedBox(height: featureGap),
                      _heroFeatureRow(Icons.sync_rounded, 'Real-Time Sync with GS Health Mobile App'),
                    ],
                  ),
                  SizedBox(height: sectionGap),
                  Container(
                    padding: EdgeInsets.all(isCompactHeight ? 11 : 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.shield_outlined, color: Color(0xFF93C5FD), size: 19),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Restricted to authorized GS Health Admin and Sub-Admin accounts. Patients, Doctors, and Clinics continue using the GS Health mobile app.',
                            style: TextStyle(fontSize: 11.8, color: Color(0xFFE2E8F0), height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _heroFeatureRow(IconData icon, String label) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: const Color(0xFF93C5FD)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: Colors.white),
          ),
        ),
      ],
    );
  }

  Widget _buildSignInCard() {
    final canResend = !_isBusy && _resendCooldownSeconds == 0;

    return Material(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: AppTheme.gsNavy.withValues(alpha: 0.09),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: const Icon(Icons.admin_panel_settings_rounded, color: AppTheme.gsNavy, size: 22),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Administrator Sign In',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTheme.gsNavy),
                      ),
                      Text(
                        'Mobile OTP Verification • Admin & Sub-Admin only',
                        style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            if (_errorMessage != null)
              Container(
                key: const Key('admin_web_login_error'),
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.gpp_bad_outlined, color: AppTheme.gsRed, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF991B1B)),
                      ),
                    ),
                  ],
                ),
              ),

            if (_infoMessage != null)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Text(
                  _infoMessage!,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF065F46)),
                ),
              ),

            if (_devOtpBanner != null)
              Container(
                key: const Key('admin_web_staging_otp_banner'),
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF93C5FD)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.key_rounded, color: AppTheme.gsNavy, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SelectableText(
                        'Staging Test OTP: $_devOtpBanner',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                          color: AppTheme.gsNavy,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            TextField(
              key: const Key('admin_web_phone_input'),
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              onChanged: (_) {
                if (_errorMessage != null || _infoMessage != null || _isCooldownError) {
                  setState(() {
                    _errorMessage = null;
                    _infoMessage = null;
                    _isCooldownError = false;
                  });
                }
              },
              decoration: InputDecoration(
                labelText: 'Registered Admin Mobile Number',
                hintText: '10-digit mobile number',
                prefixText: '+91 ',
                prefixIcon: const Icon(Icons.phone_outlined, size: 19),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onSubmitted: (_) => _otpSent ? _handleVerifyOtpAndSignIn() : _handleSendOtp(),
            ),

            if (_shouldShowStagingQaKeyField) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('admin_web_staging_qa_key_input'),
                controller: _stagingQaKeyController,
                obscureText: _obscureStagingQaKey,
                autocorrect: false,
                enableSuggestions: false,
                autofillHints: null,
                decoration: InputDecoration(
                  labelText: 'Staging QA Access Key',
                  hintText: 'Entered in memory only (never saved)',
                  prefixIcon: const Icon(Icons.vpn_key_outlined, size: 19),
                  suffixIcon: IconButton(
                    key: const Key('admin_web_staging_qa_key_toggle'),
                    tooltip: _obscureStagingQaKey ? 'Show key' : 'Hide key',
                    onPressed: () => setState(() => _obscureStagingQaKey = !_obscureStagingQaKey),
                    icon: Icon(
                      _obscureStagingQaKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                      size: 19,
                    ),
                  ),
                  helperText: 'Staging QA only • Kept in memory & cleared automatically after sign-in',
                  helperMaxLines: 2,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onSubmitted: (_) => _otpSent ? _handleVerifyOtpAndSignIn() : _handleSendOtp(),
              ),
            ],

            if (_otpSent) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('admin_web_otp_input'),
                controller: _otpController,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: InputDecoration(
                  labelText: 'One-Time Verification Code',
                  hintText: 'Enter 6-digit OTP',
                  counterText: '',
                  prefixIcon: const Icon(Icons.pin_outlined, size: 19),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onSubmitted: (_) => _handleVerifyOtpAndSignIn(),
              ),
            ],

            const SizedBox(height: 18),
            ElevatedButton.icon(
              key: Key(_otpSent ? 'admin_web_verify_otp_btn' : 'admin_web_send_otp_btn'),
              onPressed: _isBusy ? null : (_otpSent ? _handleVerifyOtpAndSignIn : () => _handleSendOtp()),
              icon: _isBusy
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                    )
                  : Icon(_otpSent ? Icons.verified_user_rounded : Icons.arrow_forward_rounded, size: 18),
              label: Text(
                _isBusy
                    ? 'Please wait...'
                    : (_otpSent ? 'Verify & Enter Admin Console' : 'Send Verification Code'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.gsNavy,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),

            if (_otpSent) ...[
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton(
                    key: const Key('admin_web_resend_otp_btn'),
                    onPressed: canResend ? () => _handleSendOtp(isResend: true) : null,
                    child: Text(
                      _resendCooldownSeconds > 0
                          ? 'Resend verification code in ${_resendCooldownSeconds}s'
                          : 'Resend verification code',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: canResend ? AppTheme.gsNavy : AppTheme.textMuted,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const Key('admin_web_cancel_otp_btn'),
                    onPressed: _isBusy ? null : _handleCancelOtpFlow,
                    child: const Text(
                      'Cancel',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 18),
            const Divider(height: 1),
            const SizedBox(height: 12),
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'GS Health Admin Web',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textMuted, fontWeight: FontWeight.w600),
                  ),
                ),
                SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'HTTPS / JWT Protected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF059669), fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
