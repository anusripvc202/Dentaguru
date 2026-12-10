import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/models/user_session.dart';
import '../../../../core/services/api_service.dart';
import '../../../../core/services/session_service.dart';
import '../../../../core/theme/app_theme.dart';

/// Doctor Profile / Settings — Active Devices & Multi-Device Session Management
///
/// Displays all active authenticated sessions belonging to the logged-in doctor,
/// supports remote logout of any individual device (without affecting other devices),
/// and provides a "Log out from all devices" action.
class DoctorActiveDevicesSection extends StatefulWidget {
  final VoidCallback? onCurrentDeviceLoggedOut;

  const DoctorActiveDevicesSection({
    super.key,
    this.onCurrentDeviceLoggedOut,
  });

  @override
  State<DoctorActiveDevicesSection> createState() => _DoctorActiveDevicesSectionState();
}

class _DoctorActiveDevicesSectionState extends State<DoctorActiveDevicesSection> {
  List<DeviceSessionInfo> _sessions = const [];
  bool _isLoading = true;
  String? _errorMessage;
  String? _revokingSessionId;
  bool _isLoggingOutAll = false;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  Future<void> _loadSessions() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final res = await ApiService().fetchActiveDeviceSessions();
    if (!mounted) return;

    if (res['success'] == true) {
      final rawList = res['sessions'] is List ? res['sessions'] as List : const [];
      final parsed = rawList
          .whereType<Map>()
          .map((m) => DeviceSessionInfo.fromJson(Map<String, dynamic>.from(m)))
          .where((s) => s.id.isNotEmpty)
          .toList();
      setState(() {
        _sessions = parsed;
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }

    final code = (res['code'] ?? '').toString().trim().toUpperCase();
    if (res['statusCode'] == 401 && (code == 'SESSION_REVOKED' || code == 'SESSION_EXPIRED')) {
      await _finishCurrentDeviceSignOut();
      return;
    }

    setState(() {
      _sessions = const [];
      _isLoading = false;
      _errorMessage = (res['message'] ?? 'Unable to load active devices.').toString();
    });
  }

  Future<void> _finishCurrentDeviceSignOut() async {
    await SessionService().clearSession(notifyBackend: false);
    if (!mounted) return;
    if (widget.onCurrentDeviceLoggedOut != null) {
      widget.onCurrentDeviceLoggedOut!();
      return;
    }
    try {
      context.go('/login');
    } catch (_) {}
  }

  void _showSnack(String message, {bool isError = false}) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppTheme.gsRed : AppTheme.gsNavy,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmRevokeSingleDevice(DeviceSessionInfo session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          session.isCurrentDevice ? 'Log out this device?' : 'Log out device remotely?',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: Text(
          session.isCurrentDevice
              ? 'You will be signed out on this device only. Your other signed-in devices will remain active.'
              : 'Log out "${session.deviceName}"? That device will be signed out immediately, while your other devices remain active.',
          style: const TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: Key('confirm_revoke_device_${session.id}'),
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Log out'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _revokingSessionId = session.id);
    try {
      final res = await ApiService().revokeDeviceSession(sessionId: session.id);
      if (!mounted) return;

      if (res['success'] == true) {
        if (session.isCurrentDevice || res['revokedCurrentDevice'] == true) {
          await _finishCurrentDeviceSignOut();
          return;
        }
        setState(() {
          _sessions = _sessions.where((s) => s.id != session.id).toList();
          _revokingSessionId = null;
        });
        _showSnack('Logged out "${session.deviceName}" remotely.');
        return;
      }

      setState(() => _revokingSessionId = null);
      _showSnack(
        (res['message'] ?? 'Could not log out selected device.').toString(),
        isError: true,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _revokingSessionId = null);
        _showSnack('Could not log out selected device.', isError: true);
      }
    }
  }

  Future<void> _confirmLogoutAllDevices() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text(
          'Log out from all devices?',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        content: const Text(
          'This will immediately sign out your doctor account from all phones, tablets, laptops, and browsers — including this device.',
          style: TextStyle(fontSize: 13.5, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('confirm_logout_all_devices_btn'),
            onPressed: () => Navigator.of(dlgCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.gsRed,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: const Text('Log out all'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isLoggingOutAll = true);
    try {
      final res = await ApiService().logoutAllDeviceSessions(keepCurrent: false);
      if (!mounted) return;

      if (res['success'] == true) {
        await _finishCurrentDeviceSignOut();
        if (mounted) {
          setState(() {
            _isLoggingOutAll = false;
            _sessions = const [];
          });
        }
        return;
      }

      setState(() => _isLoggingOutAll = false);
      _showSnack(
        (res['message'] ?? 'Could not log out all devices.').toString(),
        isError: true,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _isLoggingOutAll = false);
        _showSnack('Could not log out all devices.', isError: true);
      }
    }
  }

  IconData _deviceIcon(DeviceSessionInfo s) {
    switch (s.deviceType) {
      case 'tablet':
        return Icons.tablet_mac_rounded;
      case 'desktop':
        return Icons.laptop_mac_rounded;
      case 'web':
        return Icons.language_rounded;
      case 'mobile':
      default:
        return Icons.smartphone_rounded;
    }
  }

  String _formatLastActive(DateTime? dt) {
    if (dt == null) return 'Active recently';
    final local = dt.toLocal();
    final diff = DateTime.now().difference(local);
    if (diff.inSeconds < 60) return 'Active just now';
    if (diff.inMinutes < 60) return 'Last active ${diff.inMinutes}m ago';
    if (diff.inHours < 24) return 'Last active ${diff.inHours}h ago';
    if (diff.inDays < 7) return 'Last active ${diff.inDays}d ago';
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return 'Last active $dd/$mm/${local.year} $hh:$min';
  }

  String _formatPlatformLabel(DeviceSessionInfo s) {
    final p = s.platform.trim();
    if (p.isEmpty || p == 'unknown') return '';
    switch (p.toLowerCase()) {
      case 'ios':
        return 'iOS';
      case 'macos':
        return 'macOS';
      case 'android':
        return 'Android';
      case 'windows':
        return 'Windows';
      case 'web':
        return 'Web';
      case 'linux':
        return 'Linux';
      default:
        return p[0].toUpperCase() + p.substring(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('doctor_active_devices_section'),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppTheme.gsNavy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.devices_rounded,
                  size: 19,
                  color: AppTheme.gsNavy,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Flexible(
                          child: Text(
                            'ACTIVE DEVICES',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                              letterSpacing: 0.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!_isLoading && _sessions.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Container(
                            key: const Key('active_devices_count_badge'),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.gsNavy.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${_sessions.length}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.gsNavy,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Phones, tablets & laptops signed in to your account',
                      style: TextStyle(
                        fontSize: 12,
                        color: Color(0xFF64748B),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('active_devices_refresh_button'),
                tooltip: 'Refresh active devices',
                onPressed: _isLoading ? null : _loadSessions,
                icon: _isLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsNavy),
                      )
                    : const Icon(Icons.refresh_rounded, size: 19, color: AppTheme.gsNavy),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          const SizedBox(height: 14),

          if (_isLoading && _sessions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: CircularProgressIndicator(strokeWidth: 2.2, color: AppTheme.gsNavy),
              ),
            )
          else if (_errorMessage != null)
            Container(
              key: const Key('active_devices_error_state'),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _errorMessage!,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569), height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _loadSessions,
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: const Text('Retry'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.gsNavy,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    ),
                  ),
                ],
              ),
            )
          else if (_sessions.isEmpty)
            Container(
              key: const Key('active_devices_empty_state'),
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: const Text(
                'No active device sessions found.',
                style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
              ),
            )
          else ...[
            ..._sessions.map((session) {
              final isRevokingThis = _revokingSessionId == session.id;
              final platformLabel = _formatPlatformLabel(session);
              final lastActiveLabel = _formatLastActive(session.lastActiveAt ?? session.createdAt);

              return Container(
                key: Key('active_device_tile_${session.id}'),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: session.isCurrentDevice
                      ? AppTheme.gsNavy.withValues(alpha: 0.04)
                      : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: session.isCurrentDevice
                        ? AppTheme.gsNavy.withValues(alpha: 0.22)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Icon(
                        _deviceIcon(session),
                        size: 20,
                        color: AppTheme.gsNavy,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                session.deviceName,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (session.isCurrentDevice)
                                Container(
                                  key: const Key('active_device_current_badge'),
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFECFDF5),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: const Color(0xFFA7F3D0)),
                                  ),
                                  child: const Text(
                                    'This device',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFF047857),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            [
                              if (platformLabel.isNotEmpty) platformLabel,
                              lastActiveLabel,
                            ].join(' • '),
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      key: Key('active_device_logout_${session.id}'),
                      onPressed: (isRevokingThis || _isLoggingOutAll)
                          ? null
                          : () => _confirmRevokeSingleDevice(session),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.gsRed,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        minimumSize: const Size(0, 32),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: isRevokingThis
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsRed),
                            )
                          : const Text(
                              'Log out',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('active_devices_logout_all_button'),
                onPressed: _isLoggingOutAll ? null : _confirmLogoutAllDevices,
                icon: _isLoggingOutAll
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.gsRed),
                      )
                    : const Icon(Icons.logout_rounded, size: 16, color: AppTheme.gsRed),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Log out from all devices',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.gsRed,
                    ),
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppTheme.gsRed.withValues(alpha: 0.05),
                  side: BorderSide(color: AppTheme.gsRed.withValues(alpha: 0.3)),
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
